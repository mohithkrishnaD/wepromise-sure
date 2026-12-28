import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:intl/intl.dart';
import '../models/account.dart';
import '../models/category.dart' as models;
import '../providers/auth_provider.dart';
import '../providers/categories_provider.dart';
import '../providers/privacy_provider.dart';
import '../providers/transactions_provider.dart';
import '../services/log_service.dart';
import '../services/connectivity_service.dart';
import '../services/transfers_service.dart';
import '../utils/amount_parser.dart';
import '../utils/money_masker.dart';
import '../widgets/sure_segmented_control.dart';
import '../l10n/app_localizations.dart';

class TransactionFormScreen extends StatefulWidget {
  final Account account;
  final List<Account>? availableAccounts;
  final String? initialAmount;
  final String? initialName;
  final String? initialDate;
  final String? initialNature;
  final String? initialNotes;

  const TransactionFormScreen({
    super.key,
    required this.account,
    this.availableAccounts,
    this.initialAmount,
    this.initialName,
    this.initialDate,
    this.initialNature,
    this.initialNotes,
  });

  @override
  State<TransactionFormScreen> createState() => _TransactionFormScreenState();
}

class _TransactionFormScreenState extends State<TransactionFormScreen> {
  final _formKey = GlobalKey<FormState>();
  final _amountController = TextEditingController();
  final _dateController = TextEditingController();
  final _nameController = TextEditingController();
  final _log = LogService.instance;

  late Account _selectedAccount;
  Account? _destinationAccount;
  String _nature = 'expense';
  bool _showMoreFields = false;
  bool _isSubmitting = false;
  int _batchSavedCount = 0;
  models.Category? _selectedCategory;

  @override
  void initState() {
    super.initState();
    _selectedAccount = widget.account;
    if (widget.initialNature == 'income' || widget.initialNature == 'expense') {
      _nature = widget.initialNature!;
    }
    if (widget.initialAmount != null && widget.initialAmount!.trim().isNotEmpty) {
      _amountController.text = widget.initialAmount!.trim();
    }
    if (widget.initialDate != null && widget.initialDate!.trim().isNotEmpty) {
      final rawDate = widget.initialDate!.trim().replaceAll('-', '/');
      _dateController.text = rawDate;
    } else {
      final now = DateTime.now();
      _dateController.text = DateFormat('yyyy/MM/dd').format(now);
    }
    if (widget.initialName != null && widget.initialName!.trim().isNotEmpty) {
      _nameController.text = widget.initialName!.trim();
      _showMoreFields = true;
    }
    _syncDestinationAccount();
    _fetchCategories();
  }

  void _syncDestinationAccount() {
    final all = widget.availableAccounts;
    if (all == null || all.length < 2) {
      _destinationAccount = null;
      return;
    }
    final others = all.where((a) => a.id != _selectedAccount.id).toList();
    if (others.isEmpty) {
      _destinationAccount = null;
      return;
    }
    if (_destinationAccount == null ||
        _destinationAccount!.id == _selectedAccount.id ||
        !others.any((a) => a.id == _destinationAccount!.id)) {
      _destinationAccount = others.firstWhere(
        (a) => a.accountType == 'credit_card',
        orElse: () => others.first,
      );
    }
  }

  Future<void> _fetchCategories() async {
    final authProvider = Provider.of<AuthProvider>(context, listen: false);
    final categoriesProvider = Provider.of<CategoriesProvider>(
      context,
      listen: false,
    );
    final accessToken = await authProvider.getValidAccessToken();
    if (accessToken != null) {
      categoriesProvider.fetchCategories(accessToken: accessToken);
    }
  }

  @override
  void dispose() {
    _amountController.dispose();
    _dateController.dispose();
    _nameController.dispose();
    super.dispose();
  }

  String? _validateAmount(String? value) {
    final l = AppLocalizations.of(context);
    if (value == null || value.trim().isEmpty) {
      return l.transactionFormAmountRequiredPrompt;
    }

    final double amount;
    try {
      amount = AmountParser.parse(value, locale: _currentLocaleName()).value;
    } on FormatException {
      return l.transactionFormAmountInvalidNumber;
    }

    if (amount <= 0) {
      return l.transactionFormAmountTooSmall;
    }

    return null;
  }

  String _currentLocaleName() {
    return Localizations.maybeLocaleOf(context)?.toString() ??
        Intl.getCurrentLocale();
  }

  Future<void> _selectDate() async {
    final DateTime? picked = await showDatePicker(
      context: context,
      initialDate: DateTime.now(),
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );

    if (picked != null && mounted) {
      setState(() {
        _dateController.text = DateFormat('yyyy/MM/dd').format(picked);
      });
    }
  }

  Future<void> _handleSubmit({bool addAnother = false}) async {
    if (!_formKey.currentState!.validate()) {
      return;
    }

    setState(() {
      _isSubmitting = true;
    });

    _log.info('TransactionForm', 'Starting transaction creation...');

    final l = AppLocalizations.of(context);

    try {
      final authProvider = Provider.of<AuthProvider>(context, listen: false);
      final transactionsProvider = Provider.of<TransactionsProvider>(
        context,
        listen: false,
      );
      final accessToken = await authProvider.getValidAccessToken();

      if (accessToken == null) {
        _log.warning(
          'TransactionForm',
          'Access token is null, session expired',
        );
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(l.transactionFormSessionExpired),
              backgroundColor: Colors.red,
            ),
          );
          await authProvider.logout();
        }
        return;
      }

      final parsedDate = DateFormat('yyyy/MM/dd').parse(_dateController.text);
      final apiDate = DateFormat('yyyy-MM-dd').format(parsedDate);
      final canonicalAmount = AmountParser.canonicalize(
        _amountController.text,
        locale: _currentLocaleName(),
      );

      bool success = false;
      String? customError;

      if (_nature == 'transfer') {
        if (_destinationAccount == null ||
            _destinationAccount!.id == _selectedAccount.id) {
          customError = 'Select a different destination account or card.';
        } else {
          final transferRes = await TransfersService().createTransfer(
            accessToken: accessToken,
            fromAccountId: _selectedAccount.id,
            toAccountId: _destinationAccount!.id,
            amount: canonicalAmount,
            date: apiDate,
          );
          success = transferRes['success'] == true;
          if (!success) {
            customError = transferRes['error']?.toString();
          }
        }
      } else {
        final trimmedName = _nameController.text.trim();
        final effectiveName = trimmedName.isNotEmpty
            ? trimmedName
            : (_nature == 'income' ? 'Income' : 'Expense');

        success = await transactionsProvider.createTransaction(
          accessToken: accessToken,
          accountId: _selectedAccount.id,
          name: effectiveName,
          date: apiDate,
          amount: canonicalAmount,
          currency: _selectedAccount.currency,
          nature: _nature,
          notes: widget.initialNotes ?? 'This transaction via mobile app.',
          categoryId: _selectedCategory?.id,
          categoryName: _selectedCategory?.name,
        );
      }

      if (mounted) {
        if (success) {
          final connectivityService = Provider.of<ConnectivityService>(
            context,
            listen: false,
          );
          final isOnline = connectivityService.isOnline;

          if (addAnother) {
            setState(() {
              _batchSavedCount += 1;
              _amountController.clear();
              _nameController.clear();
              _selectedCategory = null;
            });
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  'Saved (#$_batchSavedCount). Ready for next entry.',
                ),
                backgroundColor: Colors.green,
                duration: const Duration(seconds: 2),
              ),
            );
          } else {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  _nature == 'transfer'
                      ? 'Transfer created on laptop server'
                      : (isOnline
                          ? l.transactionFormCreateSuccessOnline
                          : l.transactionFormCreateSuccessOffline),
                ),
                backgroundColor: Colors.green,
              ),
            );
            Navigator.pop(context, true);
          }
        } else {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(customError ?? l.transactionFormCreateFailed),
              backgroundColor: Colors.red,
            ),
          );
        }
      }
    } catch (e) {
      _log.error(
        'TransactionForm',
        'Exception during transaction creation: $e',
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(l.transactionFormGenericError(e.toString())),
            backgroundColor: Colors.red,
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _isSubmitting = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final colorScheme = Theme.of(context).colorScheme;
    final hideAmounts = context.watch<PrivacyProvider>().hidden;

    return Container(
      decoration: BoxDecoration(
        color: Theme.of(context).scaffoldBackgroundColor,
        borderRadius: const BorderRadius.only(
          topLeft: Radius.circular(20),
          topRight: Radius.circular(20),
        ),
      ),
      child: DraggableScrollableSheet(
        initialChildSize: 0.9,
        minChildSize: 0.5,
        maxChildSize: 0.95,
        expand: false,
        builder: (context, scrollController) {
          return Column(
            children: [
              // Handle bar
              Container(
                margin: const EdgeInsets.only(top: 12, bottom: 8),
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.grey[300],
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              // Title
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 24,
                  vertical: 8,
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      l.transactionFormNewTitle,
                      style: Theme.of(context).textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close),
                      onPressed: () =>
                          Navigator.pop(context, _batchSavedCount > 0),
                    ),
                  ],
                ),
              ),
              if (_batchSavedCount > 0)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Chip(
                    label: Text(
                      'Saved $_batchSavedCount transaction${_batchSavedCount == 1 ? '' : 's'} in this batch',
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                ),
              const Divider(height: 1),
              // Form content
              Expanded(
                child: SingleChildScrollView(
                  controller: scrollController,
                  padding: EdgeInsets.only(
                    left: 24,
                    right: 24,
                    top: 16,
                    bottom: MediaQuery.of(context).viewInsets.bottom + 24,
                  ),
                  child: Form(
                    key: _formKey,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Account info / switcher card
                        Card(
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                if (widget.availableAccounts != null &&
                                    widget.availableAccounts!.length > 1) ...[
                                  DropdownButtonFormField<String>(
                                    value: widget.availableAccounts!
                                            .any((a) => a.id == _selectedAccount.id)
                                        ? _selectedAccount.id
                                        : null,
                                    isExpanded: true,
                                    decoration: const InputDecoration(
                                      labelText: 'Account',
                                      prefixIcon: Icon(
                                        Icons.account_balance_wallet,
                                      ),
                                      contentPadding: EdgeInsets.symmetric(
                                        horizontal: 12,
                                        vertical: 8,
                                      ),
                                    ),
                                    items: widget.availableAccounts!
                                        .map(
                                          (acc) => DropdownMenuItem<String>(
                                            value: acc.id,
                                            child: Text(
                                              '${acc.name} (${acc.displayAccountType})',
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                          ),
                                        )
                                        .toList(),
                                    onChanged: (selectedId) {
                                      if (selectedId == null) return;
                                      final matched = widget.availableAccounts!
                                          .firstWhere((a) => a.id == selectedId);
                                      setState(() {
                                        _selectedAccount = matched;
                                        _syncDestinationAccount();
                                      });
                                    },
                                  ),
                                  const SizedBox(height: 8),
                                ],
                                Row(
                                  children: [
                                    Icon(
                                      _selectedAccount.accountType ==
                                              'credit_card'
                                          ? Icons.credit_card
                                          : Icons.account_balance_wallet,
                                      color: colorScheme.primary,
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            _selectedAccount.name,
                                            style: Theme.of(context)
                                                .textTheme
                                                .titleMedium
                                                ?.copyWith(
                                                  fontWeight: FontWeight.bold,
                                                ),
                                          ),
                                          const SizedBox(height: 4),
                                          Text(
                                            '${MoneyMasker.mask(_selectedAccount.balance, hidden: hideAmounts)} ${_selectedAccount.currency}',
                                            style: Theme.of(context)
                                                .textTheme
                                                .bodyMedium
                                                ?.copyWith(
                                                  color: colorScheme
                                                      .onSurfaceVariant,
                                                ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 24),

                        // Transaction type selection
                        Text(
                          l.transactionFormTypeLabel,
                          style: Theme.of(context).textTheme.titleSmall
                              ?.copyWith(fontWeight: FontWeight.w600),
                        ),
                        const SizedBox(height: 8),
                        SureSegmentedControl<String>(
                          selected: _nature,
                          onChanged: (value) {
                            setState(() {
                              _nature = value;
                            });
                          },
                          segments: [
                            SureSegment<String>(
                              value: 'expense',
                              label: l.transactionFormTypeExpense,
                              icon: const Icon(Icons.arrow_downward),
                            ),
                            SureSegment<String>(
                              value: 'income',
                              label: l.transactionFormTypeIncome,
                              icon: const Icon(Icons.arrow_upward),
                            ),
                            if (widget.availableAccounts != null &&
                                widget.availableAccounts!.length > 1)
                              const SureSegment<String>(
                                value: 'transfer',
                                label: 'Transfer',
                                icon: Icon(Icons.swap_horiz),
                              ),
                          ],
                        ),
                        if (_nature == 'transfer' &&
                            widget.availableAccounts != null) ...[
                          const SizedBox(height: 16),
                          DropdownButtonFormField<String>(
                            value: _destinationAccount?.id,
                            isExpanded: true,
                            decoration: const InputDecoration(
                              labelText: 'To Account / Pay Credit Card *',
                              prefixIcon: Icon(Icons.credit_card),
                              border: OutlineInputBorder(),
                            ),
                            items: widget.availableAccounts!
                                .where((a) => a.id != _selectedAccount.id)
                                .map(
                                  (acc) => DropdownMenuItem<String>(
                                    value: acc.id,
                                    child: Text(
                                      '${acc.name} (${acc.displayAccountType})',
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                )
                                .toList(),
                            onChanged: (id) {
                              if (id == null) return;
                              final matched = widget.availableAccounts!
                                  .firstWhere((a) => a.id == id);
                              setState(() {
                                _destinationAccount = matched;
                              });
                            },
                          ),
                        ],
                        const SizedBox(height: 24),

                          // Amount field
                        TextFormField(
                          controller: _amountController,
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          decoration: InputDecoration(
                            labelText: '${l.transactionFormAmountLabel} *',
                            prefixIcon: const Icon(Icons.attach_money),
                            suffixText: _selectedAccount.currency,
                            helperText: l.transactionFormAmountHelper,
                          ),
                          validator: _validateAmount,
                        ),
                        const SizedBox(height: 24),

                        // More button
                        TextButton.icon(
                          onPressed: () {
                            setState(() {
                              _showMoreFields = !_showMoreFields;
                            });
                          },
                          icon: Icon(
                            _showMoreFields
                                ? Icons.expand_less
                                : Icons.expand_more,
                          ),
                          label: Text(
                            _showMoreFields
                                ? l.transactionFormLess
                                : l.transactionFormMore,
                          ),
                        ),

                        // Optional fields (shown when More is clicked)
                        if (_showMoreFields) ...[
                          const SizedBox(height: 16),

                          // Date field
                          TextFormField(
                            controller: _dateController,
                            readOnly: true,
                            decoration: InputDecoration(
                              labelText: l.transactionFormDateLabel,
                              prefixIcon: const Icon(Icons.calendar_today),
                              helperText: l.transactionFormDateHelper,
                            ),
                            onTap: _selectDate,
                          ),
                          const SizedBox(height: 16),

                          // Name field
                          TextFormField(
                            controller: _nameController,
                            decoration: InputDecoration(
                              labelText: l.transactionFormNameLabel,
                              prefixIcon: const Icon(Icons.label),
                              helperText: l.transactionFormNameHelper,
                            ),
                          ),
                          const SizedBox(height: 16),

                          // Category picker
                          Consumer<CategoriesProvider>(
                            builder: (context, categoriesProvider, _) {
                              if (categoriesProvider.isLoading) {
                                return InputDecorator(
                                  decoration: InputDecoration(
                                    labelText: l.transactionFormCategoryLabel,
                                    prefixIcon: const Icon(Icons.category),
                                  ),
                                  child: Text(
                                    l.transactionFormCategoryLoading,
                                  ),
                                );
                              }

                              final categories = categoriesProvider.categories;

                              return DropdownButtonFormField<String?>(
                                value: _selectedCategory?.id,
                                decoration: InputDecoration(
                                  labelText: l.transactionFormCategoryLabel,
                                  prefixIcon: const Icon(Icons.category),
                                  helperText: l.transactionFormCategoryHelper,
                                ),
                                isExpanded: true,
                                items: [
                                  DropdownMenuItem<String?>(
                                    value: null,
                                    child: Text(l.transactionFormNoCategory),
                                  ),
                                  ...categories.map((category) {
                                    return DropdownMenuItem<String?>(
                                      value: category.id,
                                      child: Text(category.displayName),
                                    );
                                  }),
                                ],
                                onChanged: (value) {
                                  setState(() {
                                    if (value == null) {
                                      _selectedCategory = null;
                                    } else {
                                      _selectedCategory = categories.firstWhere(
                                        (c) => c.id == value,
                                      );
                                    }
                                  });
                                },
                              );
                            },
                          ),
                        ],

                        const SizedBox(height: 32),

                        // Submit buttons (Single Save or Batch Save & Add Another)
                        Row(
                          children: [
                            Expanded(
                              child: ElevatedButton(
                                onPressed: _isSubmitting
                                    ? null
                                    : () => _handleSubmit(addAnother: false),
                                child: _isSubmitting
                                    ? const SizedBox(
                                        height: 20,
                                        width: 20,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                        ),
                                      )
                                    : Text(l.transactionFormCreateButton),
                              ),
                            ),
                            const SizedBox(width: 10),
                            OutlinedButton(
                              onPressed: _isSubmitting
                                  ? null
                                  : () => _handleSubmit(addAnother: true),
                              child: const Text('+ Add Another'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
