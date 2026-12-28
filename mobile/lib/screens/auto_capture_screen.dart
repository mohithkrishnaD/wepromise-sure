import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../models/account.dart';
import '../providers/accounts_provider.dart';
import '../providers/auth_provider.dart';
import '../providers/transactions_provider.dart';
import '../services/auto_capture_service.dart';
import '../services/connectivity_service.dart';
import '../theme/sure_colors.dart';
import '../theme/sure_spacing.dart';
import '../theme/sure_tokens.dart';
import 'transaction_form_screen.dart';

class AutoCaptureScreen extends StatefulWidget {
  const AutoCaptureScreen({super.key});

  @override
  State<AutoCaptureScreen> createState() => _AutoCaptureScreenState();
}

class _AutoCaptureScreenState extends State<AutoCaptureScreen>
    with WidgetsBindingObserver {
  final AutoCaptureService _service = AutoCaptureService();
  final TextEditingController _pasteController = TextEditingController();

  bool _isLoading = true;
  bool _isSyncing = false;
  bool _isApplyingRules = false;
  List<CapturedAlertItem> _pendingAlerts = const [];
  Map<String, String> _merchantRules = const {};
  final Map<String, String> _selectedAccountByAlertId = {};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _pasteController.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _refresh();
    }
  }

  Future<void> _refresh() async {
    setState(() {
      _isLoading = true;
    });
    final alerts = await _service.loadPendingAlerts();
    final rules = await _service.getMerchantRules();

    if (!mounted) return;
    final accounts = _writableAccounts(
      Provider.of<AccountsProvider>(context, listen: false).accounts,
    );
    for (final item in alerts) {
      final mKey = AutoCaptureService.normalizeMerchantKey(item.parsed.merchant);
      final ruleAccId = rules[mKey];
      final validRuleAccId = (ruleAccId != null &&
              accounts.any((a) => a.id == ruleAccId))
          ? ruleAccId
          : null;
      _selectedAccountByAlertId[item.id] = validRuleAccId ??
          _selectedAccountByAlertId[item.id] ??
          item.parsed.suggestAccount(accounts)?.id ??
          '';
    }

    setState(() {
      _pendingAlerts = alerts;
      _merchantRules = rules;
      _isLoading = false;
    });
  }

  List<CapturedAlertItem> _ruleMatchedAlerts(List<Account> accounts) {
    return _pendingAlerts.where((item) {
      final key = AutoCaptureService.normalizeMerchantKey(item.parsed.merchant);
      final accId = _merchantRules[key];
      return accId != null && accounts.any((a) => a.id == accId);
    }).toList();
  }

  Future<void> _applyAllSavedRules(List<Account> accounts) async {
    final matched = _ruleMatchedAlerts(accounts);
    if (matched.isEmpty) return;

    setState(() {
      _isApplyingRules = true;
    });
    int savedCount = 0;
    try {
      for (final item in matched) {
        final key = AutoCaptureService.normalizeMerchantKey(item.parsed.merchant);
        final accId = _merchantRules[key];
        if (accId != null) {
          _selectedAccountByAlertId[item.id] = accId;
          await _saveAlertDirectly(item, accounts, silent: true);
          savedCount += 1;
        }
      }
      await _refresh();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Auto-saved $savedCount transaction(s) matching saved merchant rules.',
            ),
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _isApplyingRules = false;
        });
      }
    }
  }

  Future<void> _pasteFromClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final clipText = data?.text?.trim() ?? '';
    if (!mounted) return;
    if (clipText.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Clipboard is empty.')),
      );
      return;
    }
    _pasteController.text = clipText;
    await _handlePasteSubmit();
  }

  List<Account> _writableAccounts(List<Account> allAccounts) {
    final preferred = allAccounts
        .where(
          (a) =>
              a.accountType == 'depository' || a.accountType == 'credit_card',
        )
        .toList();
    return preferred.isNotEmpty ? preferred : allAccounts;
  }

  Future<void> _handlePasteSubmit() async {
    final text = _pasteController.text.trim();
    if (text.isEmpty) return;

    final parsed = await _service.enqueueManualAlert(text);
    if (!mounted) return;

    if (parsed == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Could not detect a debit/credit amount in that message. Try including "Rs." or "₹" and paid/debited/credited.',
          ),
        ),
      );
      return;
    }

    _pasteController.clear();
    await _refresh();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Detected ${parsed.sourceApp} ${parsed.nature}: ₹${parsed.amount.toStringAsFixed(2)} (${parsed.merchant})',
          ),
        ),
      );
    }
  }

  Future<void> _saveAlertDirectly(
    CapturedAlertItem item,
    List<Account> accounts, {
    bool silent = false,
  }) async {
    if (accounts.isEmpty) {
      if (!silent) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('No synced accounts found yet. Connect to laptop first.'),
          ),
        );
      }
      return;
    }

    final chosenId = _selectedAccountByAlertId[item.id];
    final account = accounts.firstWhere(
      (a) => a.id == chosenId,
      orElse: () => item.parsed.suggestAccount(accounts) ?? accounts.first,
    );

    final authProvider = Provider.of<AuthProvider>(context, listen: false);
    final transactionsProvider = Provider.of<TransactionsProvider>(
      context,
      listen: false,
    );
    final accessToken = await authProvider.getValidAccessToken();
    if (accessToken == null) {
      if (mounted && !silent) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Session expired. Please sign in again.'),
          ),
        );
      }
      return;
    }

    final apiDate = DateFormat('yyyy-MM-dd').format(item.effectiveDate);
    final notes = StringBuffer('Auto-captured on-device from ${item.parsed.sourceApp}');
    if (item.parsed.referenceId != null) {
      notes.write(' (Ref: ${item.parsed.referenceId})');
    }

    final saved = await transactionsProvider.createTransaction(
      accessToken: accessToken,
      accountId: account.id,
      name: item.parsed.merchant,
      date: apiDate,
      amount: item.parsed.amount.toStringAsFixed(2),
      currency: account.currency,
      nature: item.parsed.nature,
      notes: notes.toString(),
    );

    if (!mounted) return;
    if (saved) {
      await _service.markAsHandled(item, recordDedupe: true);
      if (!silent) {
        await _refresh();
        if (mounted) {
          final isOnline =
              Provider.of<ConnectivityService>(context, listen: false).isOnline;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                isOnline
                    ? 'Saved ${item.parsed.merchant} to ${account.name} & syncing to laptop'
                    : 'Saved ${item.parsed.merchant} offline — will sync to laptop automatically',
              ),
            ),
          );
        }
      }
    } else if (!silent) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Failed to queue transaction locally.')),
      );
    }
  }

  Future<void> _editAndSaveAlert(
    CapturedAlertItem item,
    List<Account> accounts,
  ) async {
    if (accounts.isEmpty) return;
    final chosenId = _selectedAccountByAlertId[item.id];
    final account = accounts.firstWhere(
      (a) => a.id == chosenId,
      orElse: () => item.parsed.suggestAccount(accounts) ?? accounts.first,
    );

    final notes = StringBuffer('Captured via ${item.parsed.sourceApp}');
    if (item.parsed.referenceId != null) {
      notes.write(' (Ref: ${item.parsed.referenceId})');
    }

    final result = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => TransactionFormScreen(
        account: account,
        availableAccounts: accounts,
        initialAmount: item.parsed.amount.toStringAsFixed(2),
        initialName: item.parsed.merchant,
        initialDate: DateFormat('yyyy/MM/dd').format(item.effectiveDate),
        initialNature: item.parsed.nature,
        initialNotes: notes.toString(),
      ),
    );

    if (result == true && mounted) {
      await _service.markAsHandled(item, recordDedupe: true);
      await _refresh();
    }
  }

  Future<void> _syncNow() async {
    final authProvider = Provider.of<AuthProvider>(context, listen: false);
    final transactionsProvider = Provider.of<TransactionsProvider>(
      context,
      listen: false,
    );
    final token = await authProvider.getValidAccessToken();
    if (token == null) return;

    setState(() {
      _isSyncing = true;
    });
    try {
      await transactionsProvider.syncTransactions(accessToken: token);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Offline queue synced with laptop server.')),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _isSyncing = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = SureColors.of(context).palette;
    final accountsProvider = context.watch<AccountsProvider>();
    final txProvider = context.watch<TransactionsProvider>();
    final writableAccounts = _writableAccounts(accountsProvider.accounts);

    return Scaffold(
      appBar: AppBar(
        title: const Text('UPI & Card Auto-Capture'),
        actions: [
          if (txProvider.hasPendingTransactions)
            TextButton.icon(
              onPressed: _isSyncing ? null : _syncNow,
              icon: _isSyncing
                  ? const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.sync, size: 18),
              label: Text('Sync (${txProvider.pendingCount})'),
            ),
          IconButton(
            onPressed: _refresh,
            icon: const Icon(Icons.refresh),
            tooltip: 'Refresh captured alerts',
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _refresh,
        child: ListView(
          padding: const EdgeInsets.all(SureSpacing.xl),
          children: [
            // Share Sheet & SMS Paste status card (Play-Protect safe, zero sensitive permissions)
            Container(
              padding: const EdgeInsets.all(SureSpacing.xl),
              decoration: BoxDecoration(
                color: palette.container,
                borderRadius: BorderRadius.circular(SureTokens.radiusLg),
                border: Border.all(color: palette.borderPrimary),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        Icons.verified_user,
                        color: palette.success,
                      ),
                      const SizedBox(width: SureSpacing.md),
                      const Expanded(
                        child: Text(
                          'Share Sheet & Paste Capture Active',
                          style: TextStyle(
                            fontWeight: FontWeight.w600,
                            fontSize: 15,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: SureSpacing.sm),
                  Text(
                    'Privacy & Play-Protect safe (no SMS or notification-reading permissions). Select any PhonePe, GPay, Paytm, CRED, or bank SMS -> Share -> Sure Finances, or tap Paste Clipboard below. Queued items sync only to your laptop.',
                    style: TextStyle(
                      color: palette.textSecondary,
                      fontSize: 13,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: SureSpacing.xl),

            // Manual SMS / alert paste box
            Container(
              padding: const EdgeInsets.all(SureSpacing.xl),
              decoration: BoxDecoration(
                color: palette.container,
                borderRadius: BorderRadius.circular(SureTokens.radiusLg),
                border: Border.all(color: palette.borderPrimary),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Quick Paste SMS / Alert',
                    style: TextStyle(fontWeight: FontWeight.w600, fontSize: 15),
                  ),
                  const SizedBox(height: SureSpacing.sm),
                  TextField(
                    controller: _pasteController,
                    maxLines: 3,
                    decoration: const InputDecoration(
                      hintText:
                          'e.g. "Paid Rs. 240 to Swiggy via PhonePe" or "Rs.1,850 spent on HDFC Card x5678 at Amazon"',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: SureSpacing.md),
                  Row(
                    children: [
                      Expanded(
                        child: ElevatedButton.icon(
                          onPressed: _handlePasteSubmit,
                          icon: const Icon(Icons.auto_fix_high, size: 18),
                          label: const Text('Parse & Queue'),
                        ),
                      ),
                      const SizedBox(width: SureSpacing.sm),
                      OutlinedButton.icon(
                        onPressed: _pasteFromClipboard,
                        icon: const Icon(Icons.content_paste, size: 18),
                        label: const Text('Paste'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: SureSpacing.xxl),

            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'Pending Review (${_pendingAlerts.length})',
                  style: const TextStyle(
                    fontWeight: FontWeight.w600,
                    fontSize: 16,
                  ),
                ),
                if (writableAccounts.isEmpty)
                  Text(
                    'Sync laptop accounts first',
                    style: TextStyle(color: palette.warning, fontSize: 12),
                  )
                else if (_ruleMatchedAlerts(writableAccounts).isNotEmpty)
                  TextButton.icon(
                    onPressed: _isApplyingRules
                        ? null
                        : () => _applyAllSavedRules(writableAccounts),
                    icon: const Icon(Icons.bolt, size: 16),
                    label: Text(
                      'Apply Rules (${_ruleMatchedAlerts(writableAccounts).length})',
                    ),
                  ),
              ],
            ),
            const SizedBox(height: SureSpacing.md),

            if (_isLoading)
              const Padding(
                padding: EdgeInsets.all(24),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (_pendingAlerts.isEmpty)
              Container(
                padding: const EdgeInsets.all(SureSpacing.xxl),
                decoration: BoxDecoration(
                  color: palette.surfaceInset,
                  borderRadius: BorderRadius.circular(SureTokens.radiusLg),
                ),
                child: Text(
                  'No unreviewed PhonePe, GPay, Paytm, CRED, or bank alerts yet.\nPay via any UPI/card app or paste an SMS above to review and queue offline.',
                  style: TextStyle(color: palette.textSecondary, fontSize: 13),
                ),
              )
            else
              ..._pendingAlerts.map((item) {
                final parsed = item.parsed;
                final isIncome = parsed.nature == 'income';
                final chosenId = _selectedAccountByAlertId[item.id];
                final validChosen = writableAccounts.any((a) => a.id == chosenId)
                    ? chosenId
                    : parsed.suggestAccount(writableAccounts)?.id;

                return Container(
                  margin: const EdgeInsets.only(bottom: SureSpacing.md),
                  padding: const EdgeInsets.all(SureSpacing.xl),
                  decoration: BoxDecoration(
                    color: palette.container,
                    borderRadius: BorderRadius.circular(SureTokens.radiusLg),
                    border: Border.all(color: palette.borderPrimary),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: palette.surfaceInset,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              parsed.sourceApp +
                                  (parsed.accountLast4 != null
                                      ? ' ••••${parsed.accountLast4}'
                                      : ''),
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: palette.textSecondary,
                              ),
                            ),
                          ),
                          if (item.mergedDuplicates.isNotEmpty) ...[
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: palette.info.withValues(alpha: 0.12),
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Text(
                                'Merged +${item.mergedDuplicates.length}',
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w600,
                                  color: palette.info,
                                ),
                              ),
                            ),
                          ],
                          const Spacer(),
                          Text(
                            '${isIncome ? '+' : '-'}₹${parsed.amount.toStringAsFixed(2)}',
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 16,
                              color: isIncome
                                  ? palette.success
                                  : palette.destructive,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: SureSpacing.sm),
                      Text(
                        parsed.merchant,
                        style: const TextStyle(
                          fontWeight: FontWeight.w600,
                          fontSize: 15,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        item.text,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: palette.textSecondary,
                          fontSize: 12,
                        ),
                      ),
                      if (writableAccounts.isNotEmpty) ...[
                        const SizedBox(height: SureSpacing.md),
                        DropdownButtonFormField<String>(
                          value: validChosen,
                          isExpanded: true,
                          decoration: const InputDecoration(
                            labelText: 'Save to Account / Card',
                            isDense: true,
                            border: OutlineInputBorder(),
                          ),
                          items: writableAccounts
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
                          onChanged: (val) {
                            if (val == null) return;
                            setState(() {
                              _selectedAccountByAlertId[item.id] = val;
                            });
                          },
                        ),
                      ],
                      const SizedBox(height: SureSpacing.md),
                      Row(
                        children: [
                          Expanded(
                            child: ElevatedButton.icon(
                              onPressed: writableAccounts.isEmpty
                                  ? null
                                  : () => _saveAlertDirectly(
                                        item,
                                        writableAccounts,
                                      ),
                              icon: const Icon(Icons.check, size: 16),
                              label: const Text('Save Offline'),
                            ),
                          ),
                          const SizedBox(width: SureSpacing.sm),
                          OutlinedButton(
                            onPressed: writableAccounts.isEmpty
                                ? null
                                : () => _editAndSaveAlert(
                                      item,
                                      writableAccounts,
                                    ),
                            child: const Text('Edit'),
                          ),
                          IconButton(
                            onPressed: validChosen == null
                                ? null
                                : () async {
                                    await _service.saveMerchantRule(
                                      parsed.merchant,
                                      validChosen,
                                    );
                                    await _refresh();
                                    if (context.mounted) {
                                      ScaffoldMessenger.of(context).showSnackBar(
                                        SnackBar(
                                          content: Text(
                                            'Saved rule: "${parsed.merchant}" -> selected account',
                                          ),
                                        ),
                                      );
                                    }
                                  },
                            icon: Icon(
                              _merchantRules.containsKey(
                                AutoCaptureService.normalizeMerchantKey(
                                  parsed.merchant,
                                ),
                              )
                                  ? Icons.bookmark
                                  : Icons.bookmark_border,
                            ),
                            tooltip: 'Remember account for this merchant',
                          ),
                          IconButton(
                            onPressed: () async {
                              await _service.markAsHandled(
                                item,
                                recordDedupe: true,
                              );
                              await _refresh();
                            },
                            icon: const Icon(Icons.delete_outline),
                            tooltip: 'Dismiss',
                          ),
                        ],
                      ),
                    ],
                  ),
                );
              }),
          ],
        ),
      ),
    );
  }
}
