import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../models/account.dart';
import '../providers/accounts_provider.dart';
import '../providers/auth_provider.dart';
import '../services/statement_import_service.dart';
import '../theme/sure_colors.dart';
import '../theme/sure_spacing.dart';
import '../theme/sure_tokens.dart';

class StatementImportScreen extends StatefulWidget {
  const StatementImportScreen({super.key});

  @override
  State<StatementImportScreen> createState() => _StatementImportScreenState();
}

class _StatementImportScreenState extends State<StatementImportScreen> {
  final StatementImportService _service = StatementImportService();
  final TextEditingController _passwordController = TextEditingController();

  PickedDocumentFile? _pickedFile;
  String? _selectedAccountId;
  String _importType = 'TransactionImport';
  bool _autoPublish = true;
  bool _isUploading = false;
  String? _statusMessage;
  bool _lastSuccess = false;

  @override
  void dispose() {
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _pickFile() async {
    try {
      final picked = await _service.pickStatementFile();
      if (picked != null && mounted) {
        setState(() {
          _pickedFile = picked;
          _statusMessage = null;
        });
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not open file: $e')),
        );
      }
    }
  }

  Future<void> _upload() async {
    if (_pickedFile == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Pick a .pdf, .xlsx, .xls, or .csv file first.'),
        ),
      );
      return;
    }

    final authProvider = Provider.of<AuthProvider>(context, listen: false);
    final accountsProvider = Provider.of<AccountsProvider>(
      context,
      listen: false,
    );
    final token = await authProvider.getValidAccessToken();
    if (token == null) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Connect to laptop server first.')),
        );
      }
      return;
    }

    setState(() {
      _isUploading = true;
      _statusMessage = null;
    });

    try {
      final res = await _service.uploadStatement(
        accessToken: token,
        file: _pickedFile!,
        importType: _importType,
        accountId: _selectedAccountId,
        pdfPassword: _passwordController.text,
        autoPublish: _autoPublish,
      );

      if (!mounted) return;
      if (res['success'] == true) {
        await accountsProvider.fetchAccounts(
          accessToken: token,
          forceSync: true,
        );
        if (!mounted) return;
        setState(() {
          _lastSuccess = true;
          _statusMessage =
              'Uploaded "${_pickedFile!.filename}": ${res['rowsCount']} row(s) detected '
              '(${res['validRowsCount']} valid). Status: ${res['status']}.';
        });
      } else {
        setState(() {
          _lastSuccess = false;
          _statusMessage = res['error']?.toString() ?? 'Import failed.';
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _lastSuccess = false;
          _statusMessage =
              'Could not reach laptop server. Make sure laptop Docker is running on the same Wi-Fi ($e).';
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _isUploading = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = SureColors.of(context).palette;
    final accounts = context.watch<AccountsProvider>().accounts;

    return Scaffold(
      appBar: AppBar(title: const Text('Import PDF / Excel / CSV')),
      body: ListView(
        padding: const EdgeInsets.all(SureSpacing.xl),
        children: [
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
                  'Upload Bank or Credit Card Statement',
                  style: TextStyle(fontWeight: FontWeight.w600, fontSize: 16),
                ),
                const SizedBox(height: SureSpacing.xs),
                Text(
                  'Supports .pdf (including password-protected), .xlsx, .xls, and .csv. Processed locally on your laptop server — zero cloud uploads.',
                  style: TextStyle(color: palette.textSecondary, fontSize: 13),
                ),
                const SizedBox(height: SureSpacing.xl),

                DropdownButtonFormField<String>(
                  value: _importType,
                  decoration: const InputDecoration(
                    labelText: 'Import Type',
                    border: OutlineInputBorder(),
                  ),
                  items: const [
                    DropdownMenuItem(
                      value: 'TransactionImport',
                      child: Text('Transactions / Bank / Card Statement'),
                    ),
                    DropdownMenuItem(
                      value: 'TradeImport',
                      child: Text('Trades / Investment Statement'),
                    ),
                    DropdownMenuItem(
                      value: 'AccountImport',
                      child: Text('Accounts List'),
                    ),
                  ],
                  onChanged: (val) {
                    if (val != null) setState(() => _importType = val);
                  },
                ),
                const SizedBox(height: SureSpacing.lg),

                if (accounts.isNotEmpty) ...[
                  DropdownButtonFormField<String?>(
                    value: _selectedAccountId,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Target Account (Optional)',
                      border: OutlineInputBorder(),
                    ),
                    items: [
                      const DropdownMenuItem<String?>(
                        value: null,
                        child: Text('Auto-detect / Choose on Laptop'),
                      ),
                      ...accounts.map(
                        (Account a) => DropdownMenuItem<String?>(
                          value: a.id,
                          child: Text(
                            '${a.name} (${a.displayAccountType})',
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                    ],
                    onChanged: (val) => setState(() => _selectedAccountId = val),
                  ),
                  const SizedBox(height: SureSpacing.lg),
                ],

                TextField(
                  controller: _passwordController,
                  obscureText: true,
                  decoration: const InputDecoration(
                    labelText: 'PDF Password (Optional)',
                    hintText: 'Only needed for locked bank/card PDFs',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: SureSpacing.md),

                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Publish valid transactions immediately'),
                  subtitle: const Text(
                    'Turn off to review mappings in web browser before importing',
                    style: TextStyle(fontSize: 12),
                  ),
                  value: _autoPublish,
                  onChanged: (v) => setState(() => _autoPublish = v),
                ),
                const SizedBox(height: SureSpacing.md),

                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed: _isUploading ? null : _pickFile,
                    icon: const Icon(Icons.attach_file),
                    label: Text(
                      _pickedFile == null
                          ? 'Choose .pdf, .xlsx, .xls, or .csv'
                          : '${_pickedFile!.filename} (${(_pickedFile!.bytes.length / 1024).toStringAsFixed(1)} KB)',
                    ),
                  ),
                ),
                const SizedBox(height: SureSpacing.md),

                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                    onPressed: _isUploading ? null : _upload,
                    icon: _isUploading
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.cloud_upload_outlined),
                    label: Text(_isUploading ? 'Uploading & Parsing...' : 'Upload & Import'),
                  ),
                ),
              ],
            ),
          ),

          if (_statusMessage != null) ...[
            const SizedBox(height: SureSpacing.xl),
            Container(
              padding: const EdgeInsets.all(SureSpacing.lg),
              decoration: BoxDecoration(
                color: (_lastSuccess ? palette.success : palette.destructive)
                    .withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(SureTokens.radiusMd),
                border: Border.all(
                  color: _lastSuccess ? palette.success : palette.destructive,
                ),
              ),
              child: Text(
                _statusMessage!,
                style: TextStyle(
                  color: _lastSuccess ? palette.success : palette.destructive,
                  fontSize: 13,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
