import 'package:flutter/material.dart';
import '../l10n/app_localizations.dart';
import '../services/app_update_service.dart';
import '../services/preferences_service.dart';
import '../theme/sure_colors.dart';
import '../theme/sure_tokens.dart';
import '../widgets/sure_list_group.dart';
import 'auto_capture_screen.dart';
import 'budgets_screen.dart';
import 'calendar_screen.dart';
import 'cash_flow_screen.dart';
import 'india_hub_screen.dart';
import 'recent_transactions_screen.dart';
import 'statement_import_screen.dart';

class MoreScreen extends StatefulWidget {
  const MoreScreen({super.key});

  @override
  State<MoreScreen> createState() => _MoreScreenState();
}

class _MoreScreenState extends State<MoreScreen> {
  bool _indianNumbering = true;

  @override
  void initState() {
    super.initState();
    _loadPrefs();
  }

  Future<void> _loadPrefs() async {
    final val = await PreferencesService.instance.getIndianNumbering();
    if (mounted) {
      setState(() {
        _indianNumbering = val;
      });
    }
  }

  Future<void> _checkLaptopApkUpdate() async {
    final update = await AppUpdateService().checkForLaptopUpdate(
      respectDismissed: false,
    );
    if (!mounted) return;
    if (update == null || !update.available) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Could not find an APK on your laptop server (check Wi-Fi or run build-mobile-apk.bat).',
          ),
        ),
      );
      return;
    }

    showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(
          update.hasNewerBuild
              ? 'New App Update on Laptop'
              : 'Laptop APK Status',
        ),
        content: Text(
          update.hasNewerBuild
              ? 'Version v${update.version} (build ${update.remoteBuildNumber}, ${update.sizeLabel}) is ready on your laptop.\nInstalled: build ${update.installedBuildNumber}.\n\nTap Download to install over Wi-Fi.'
              : 'You already have the latest build (${update.installedBuildNumber}).\nLaptop version: v${update.version} (build ${update.remoteBuildNumber}, ${update.sizeLabel}).',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Close'),
          ),
          ElevatedButton(
            onPressed: () async {
              Navigator.pop(dialogContext);
              await AppUpdateService().openDownloadInBrowser(update.downloadUrl);
            },
            child: Text(update.hasNewerBuild ? 'Download & Update' : 'Re-download APK'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return Scaffold(
      // Setting an explicit ListView padding opts out of the scroll view's
      // automatic safe-area inset, so restore it with SafeArea (keeps the group
      // clear of the status bar / home indicator).
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            SureListGroup(
              children: [
                SureListRow(
                  leading: _iconBadge(context, Icons.dashboard_customize_outlined),
                  title: 'India Hub (Cards, Wealth, Splits & Tax)',
                  subtitle: 'EMI, Safe-to-Spend, Sinking Funds, FD/Gold, Splits, 80C/80D & Backup',
                  showChevron: true,
                  onTap: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (context) => const IndiaHubScreen(),
                      ),
                    );
                  },
                ),
                SureListRow(
                  leading: _iconBadge(context, Icons.upload_file_outlined),
                  title: 'Import PDF / Excel / CSV',
                  subtitle: 'Upload .pdf (even locked), .xlsx, .xls, or .csv to laptop',
                  showChevron: true,
                  onTap: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (context) => const StatementImportScreen(),
                      ),
                    );
                  },
                ),
                SureListRow(
                  leading: _iconBadge(context, Icons.notifications_active_outlined),
                  title: 'UPI & Card Alerts Queue',
                  subtitle: 'Share Sheet & SMS paste for PhonePe, GPay, Paytm, CRED',
                  showChevron: true,
                  onTap: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (context) => const AutoCaptureScreen(),
                      ),
                    );
                  },
                ),
                SureListRow(
                  leading: _iconBadge(context, Icons.pie_chart_outline),
                  title: l.moreBudgets,
                  subtitle: l.moreBudgetsSubtitle,
                  showChevron: true,
                  onTap: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (context) => const BudgetsScreen(),
                      ),
                    );
                  },
                ),
                SureListRow(
                  leading: _iconBadge(context, Icons.calendar_month),
                  title: l.moreCalendar,
                  subtitle: l.moreCalendarSubtitle,
                  showChevron: true,
                  onTap: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (context) => const CalendarScreen(),
                      ),
                    );
                  },
                ),
                SureListRow(
                  leading: _iconBadge(context, Icons.insights),
                  title: l.moreCashFlow,
                  subtitle: l.moreCashFlowSubtitle,
                  showChevron: true,
                  onTap: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (context) => const CashFlowScreen(),
                      ),
                    );
                  },
                ),
                SureListRow(
                  leading: _iconBadge(context, Icons.receipt_long),
                  title: l.moreRecentTransactions,
                  subtitle: l.moreRecentTransactionsSubtitle,
                  showChevron: true,
                  onTap: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (context) => const RecentTransactionsScreen(),
                      ),
                    );
                  },
                ),
              ],
            ),
            const SizedBox(height: 16),
            SureListGroup(
              children: [
                SureListRow(
                  leading: _iconBadge(context, Icons.system_update_outlined),
                  title: 'Update App from Laptop (Wi-Fi)',
                  subtitle: 'Check & install latest APK directly over local Wi-Fi',
                  showChevron: true,
                  onTap: _checkLaptopApkUpdate,
                ),
              ],
            ),
            const SizedBox(height: 12),
            SwitchListTile(
              title: const Text('Indian Numbering (Lakhs / Crores)'),
              subtitle: const Text('Format INR totals as 1,23,456 instead of 123,456'),
              value: _indianNumbering,
              onChanged: (val) async {
                setState(() => _indianNumbering = val);
                await PreferencesService.instance.setIndianNumbering(val);
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _iconBadge(BuildContext context, IconData icon) {
    final palette = SureColors.of(context).palette;
    return Container(
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: palette.surfaceInset,
        borderRadius: BorderRadius.circular(SureTokens.radiusMd),
      ),
      child: Icon(icon, color: palette.textPrimary),
    );
  }
}
