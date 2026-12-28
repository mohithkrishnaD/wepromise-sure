import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../services/api_config.dart';
import '../services/india_hub_service.dart';
import '../services/preferences_service.dart';
import '../utils/indian_format.dart';

/// Unified offline-first hub bringing Waves A, B, C, and D + Indian Finance
/// tools directly into the Android APK (zero extra risky permissions).
class IndiaHubScreen extends StatefulWidget {
  const IndiaHubScreen({super.key});

  @override
  State<IndiaHubScreen> createState() => _IndiaHubScreenState();
}

class _IndiaHubScreenState extends State<IndiaHubScreen>
    with SingleTickerProviderStateMixin {
  final _service = IndiaHubService();
  late final TabController _tabs;

  bool _indianGrouping = true;
  bool _loading = true;

  // Safe-to-Spend & Emergency Fund
  final _cashCtrl = TextEditingController(text: '0');
  final _billsCtrl = TextEditingController(text: '0');
  final _burnCtrl = TextEditingController(text: '30000');

  // EMI Calculator
  final _emiPrincipalCtrl = TextEditingController(text: '60000');
  final _emiRateCtrl = TextEditingController(text: '0');
  final _emiMonthsCtrl = TextEditingController(text: '6');
  final _emiFeeCtrl = TextEditingController(text: '199');
  MobileEmiResult? _emiResult;

  // Salary Split
  final _salaryCtrl = TextEditingController(text: '100000');

  // Persisted collections
  List<MobileSinkingFund> _funds = [];
  List<MobileFriendSplit> _splits = [];
  List<MobileFixedAsset> _assets = [];
  List<MobileWarranty> _warranties = [];
  Map<String, double> _tax = {'80C': 0, '80D': 0, '80CCD1B': 0, 'HRA': 0};

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: 3, vsync: this);
    _loadAll();
  }

  @override
  void dispose() {
    _tabs.dispose();
    _cashCtrl.dispose();
    _billsCtrl.dispose();
    _burnCtrl.dispose();
    _emiPrincipalCtrl.dispose();
    _emiRateCtrl.dispose();
    _emiMonthsCtrl.dispose();
    _emiFeeCtrl.dispose();
    _salaryCtrl.dispose();
    super.dispose();
  }

  String _fmt(double v) =>
      IndianFormat.formatAmount(v, indianGrouping: _indianGrouping);

  Future<void> _loadAll() async {
    final grouping = await PreferencesService.instance.getIndianNumbering();
    final funds = await _service.loadFunds();
    final splits = await _service.loadSplits();
    final assets = await _service.loadAssets();
    final warranties = await _service.loadWarranties();
    final tax = await _service.loadTaxDeductions();
    final safe = await _service.loadSafeSpendInputs();

    if (!mounted) return;
    setState(() {
      _indianGrouping = grouping;
      _funds = funds;
      _splits = splits;
      _assets = assets;
      _warranties = warranties;
      _tax = tax;
      _cashCtrl.text = (safe['cash'] ?? 0).toStringAsFixed(0);
      _billsCtrl.text = (safe['bills'] ?? 0).toStringAsFixed(0);
      _burnCtrl.text = (safe['monthlyBurn'] ?? 30000).toStringAsFixed(0);
      _emiResult = IndiaHubService.calculateEmi(
        principal: 60000,
        annualRatePercent: 0,
        tenureMonths: 6,
        processingFee: 199,
      );
      _loading = false;
    });
  }

  Future<void> _openWebHub(String path) async {
    final base = ApiConfig.baseUrl;
    if (base.isEmpty) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Set your laptop/Tailscale server URL in Settings first.'),
        ),
      );
      return;
    }
    final uri = Uri.parse('$base$path');
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  @override
  Widget build(BuildContext context) {
    final fyLabel = IndianFormat.financialYearLabel(DateTime.now());
    return Scaffold(
      appBar: AppBar(
        title: Text('India Hub · $fyLabel'),
        bottom: TabBar(
          controller: _tabs,
          tabs: const [
            Tab(icon: Icon(Icons.credit_card), text: 'Cards & Cash'),
            Tab(icon: Icon(Icons.trending_up), text: 'Wealth & Splits'),
            Tab(icon: Icon(Icons.shield_outlined), text: 'Tax & Backup'),
          ],
        ),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : TabBarView(
              controller: _tabs,
              children: [
                _buildCardsAndCashTab(),
                _buildWealthAndSplitsTab(),
                _buildTaxAndBackupTab(),
              ],
            ),
    );
  }

  Widget _buildCardsAndCashTab() {
    final cash = double.tryParse(_cashCtrl.text) ?? 0;
    final bills = double.tryParse(_billsCtrl.text) ?? 0;
    final safe = cash - bills;
    final now = DateTime.now();

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        _sectionCard(
          title: 'Safe to Spend (Next 30 Days)',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _cashCtrl,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(labelText: 'Liquid Cash (₹)'),
                      onChanged: (_) => setState(() {}),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: TextField(
                      controller: _billsCtrl,
                      keyboardType: TextInputType.number,
                      decoration:
                          const InputDecoration(labelText: '30d Bills & Dues (₹)'),
                      onChanged: (_) => setState(() {}),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Safe: ${_fmt(safe)}',
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                          color: safe >= 0 ? Colors.green.shade700 : Colors.red,
                          fontWeight: FontWeight.w600,
                        ),
                  ),
                  TextButton(
                    onPressed: () async {
                      await _service.saveSafeSpendInputs({
                        'cash': cash,
                        'bills': bills,
                        'monthlyBurn': double.tryParse(_burnCtrl.text) ?? 30000,
                      });
                      if (!mounted) return;
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('Saved Safe-to-Spend inputs.')),
                      );
                    },
                    child: const Text('Save'),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        _sectionCard(
          title: 'Card / No-Cost EMI Estimator',
          child: Column(
            children: [
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _emiPrincipalCtrl,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(labelText: 'Principal (₹)'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: _emiRateCtrl,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(labelText: 'Rate % p.a.'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _emiMonthsCtrl,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(labelText: 'Months'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: _emiFeeCtrl,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(labelText: 'Proc. Fee (₹)'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: () {
                    setState(() {
                      _emiResult = IndiaHubService.calculateEmi(
                        principal: double.tryParse(_emiPrincipalCtrl.text) ?? 0,
                        annualRatePercent: double.tryParse(_emiRateCtrl.text) ?? 0,
                        tenureMonths: int.tryParse(_emiMonthsCtrl.text) ?? 1,
                        processingFee: double.tryParse(_emiFeeCtrl.text) ?? 0,
                      );
                    });
                  },
                  child: const Text('Calculate EMI + GST'),
                ),
              ),
              if (_emiResult != null) ...[
                const SizedBox(height: 10),
                _kv('Monthly EMI', _fmt(_emiResult!.monthlyEmi)),
                _kv('Total Interest', _fmt(_emiResult!.totalInterest)),
                _kv('GST (18%)', _fmt(_emiResult!.totalGst)),
                _kv('Total Payable', _fmt(_emiResult!.totalPayable)),
              ],
            ],
          ),
        ),
        const SizedBox(height: 12),
        _sectionCard(
          title: 'Sinking Funds (Annual Goals)',
          trailing: IconButton(
            icon: const Icon(Icons.add),
            onPressed: _showAddFundDialog,
          ),
          child: Column(
            children: _funds.map((f) {
              return Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Text(
                            f.name,
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.delete_outline, size: 18),
                          onPressed: () async {
                            setState(() => _funds.removeWhere((x) => x.id == f.id));
                            await _service.saveFunds(_funds);
                          },
                        ),
                      ],
                    ),
                    LinearProgressIndicator(value: f.progressPercent / 100),
                    const SizedBox(height: 4),
                    Text(
                      '${_fmt(f.savedAmount)} / ${_fmt(f.targetAmount)} · Need ${_fmt(f.monthlyNeeded(now))}/mo (${f.monthsLeft(now)} mo)',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              );
            }).toList(),
          ),
        ),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          icon: const Icon(Icons.open_in_browser),
          label: const Text('Open Full Cards & UPI Rules on Laptop'),
          onPressed: () => _openWebHub('/settings/india_finance'),
        ),
      ],
    );
  }

  Widget _buildWealthAndSplitsTab() {
    final now = DateTime.now();
    final netBalances = IndiaHubService.netFriendBalances(_splits);

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        _sectionCard(
          title: 'Fixed Income & Gold (FD / PPF / EPF / NPS / Gold)',
          trailing: IconButton(
            icon: const Icon(Icons.add),
            onPressed: _showAddAssetDialog,
          ),
          child: _assets.isEmpty
              ? const Text('No entries yet. Tap + to track FD, PPF, EPF, NPS, or Gold.')
              : Column(
                  children: _assets.map((a) {
                    return ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text('${a.name} (${a.assetType})'),
                      subtitle: Text(
                        '${a.annualRatePercent}% p.a. · Principal ${_fmt(a.principal)}',
                      ),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            _fmt(a.currentValue(now)),
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                          IconButton(
                            icon: const Icon(Icons.delete_outline, size: 18),
                            onPressed: () async {
                              setState(
                                  () => _assets.removeWhere((x) => x.id == a.id));
                              await _service.saveAssets(_assets);
                            },
                          ),
                        ],
                      ),
                    );
                  }).toList(),
                ),
        ),
        const SizedBox(height: 12),
        _sectionCard(
          title: 'Friend & Trip Splits (Splitwise-Free)',
          trailing: IconButton(
            icon: const Icon(Icons.add),
            onPressed: _showAddSplitDialog,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (netBalances.isNotEmpty) ...[
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: netBalances.entries.map((e) {
                    final owesYou = e.value >= 0;
                    return Chip(
                      label: Text(
                        '${e.key}: ${owesYou ? 'Owes' : 'You owe'} ${_fmt(e.value.abs())}',
                      ),
                    );
                  }).toList(),
                ),
                const Divider(height: 20),
              ],
              if (_splits.isEmpty)
                const Text('No friend splits yet. Tap + to add one.')
              else
                ..._splits.map((s) {
                  return ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      '${s.description} · ${s.friendName}',
                      style: s.settled
                          ? const TextStyle(decoration: TextDecoration.lineThrough)
                          : null,
                    ),
                    subtitle: Text(
                      '${s.iOweThem ? 'You owe' : 'They owe'} ${_fmt(s.shareAmount)}',
                    ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (!s.settled &&
                            s.iOweThem &&
                            (s.friendUpi?.isNotEmpty ?? false))
                          IconButton(
                            tooltip: 'Pay via UPI',
                            icon: const Icon(Icons.qr_code_2),
                            onPressed: () async {
                              final uri = IndiaHubService.upiPayUri(
                                friendName: s.friendName,
                                amount: s.shareAmount,
                                upiId: s.friendUpi!,
                              );
                              if (uri != null) {
                                await launchUrl(uri,
                                    mode: LaunchMode.externalApplication);
                              }
                            },
                          ),
                        if (!s.settled)
                          IconButton(
                            tooltip: 'Mark settled',
                            icon: const Icon(Icons.check_circle_outline),
                            onPressed: () async {
                              setState(() {
                                final idx =
                                    _splits.indexWhere((x) => x.id == s.id);
                                if (idx != -1) {
                                  _splits[idx] = MobileFriendSplit(
                                    id: s.id,
                                    description: s.description,
                                    friendName: s.friendName,
                                    shareAmount: s.shareAmount,
                                    iOweThem: s.iOweThem,
                                    friendUpi: s.friendUpi,
                                    settled: true,
                                  );
                                }
                              });
                              await _service.saveSplits(_splits);
                            },
                          ),
                        IconButton(
                          icon: const Icon(Icons.delete_outline, size: 18),
                          onPressed: () async {
                            setState(
                                () => _splits.removeWhere((x) => x.id == s.id));
                            await _service.saveSplits(_splits);
                          },
                        ),
                      ],
                    ),
                  );
                }),
            ],
          ),
        ),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          icon: const Icon(Icons.open_in_browser),
          label: const Text('Open CAS PDF & Zerodha Tax Tool on Laptop'),
          onPressed: () => _openWebHub('/settings/india_wealth'),
        ),
      ],
    );
  }

  Widget _buildTaxAndBackupTab() {
    final cash = double.tryParse(_cashCtrl.text) ?? 0;
    final burn = double.tryParse(_burnCtrl.text) ?? 30000;
    final months = burn > 0 ? cash / burn : 0.0;
    final salary = double.tryParse(_salaryCtrl.text) ?? 0;
    final now = DateTime.now();

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        _sectionCard(
          title: 'Emergency Fund Meter (6-Month Target)',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: _burnCtrl,
                keyboardType: TextInputType.number,
                decoration:
                    const InputDecoration(labelText: 'Avg Monthly Spend (₹)'),
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 10),
              LinearProgressIndicator(value: (months / 6.0).clamp(0.0, 1.0)),
              const SizedBox(height: 6),
              Text('${months.toStringAsFixed(1)} / 6.0 months covered'),
            ],
          ),
        ),
        const SizedBox(height: 12),
        _sectionCard(
          title: 'Indian Tax Deductions (80C / 80D / NPS)',
          child: Column(
            children: [
              ...['80C', '80D', '80CCD1B'].map((sec) {
                final used = _tax[sec] ?? 0;
                final limit = IndiaHubService.taxLimits[sec] ?? 0;
                return Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text('$sec: ${_fmt(used)} / ${_fmt(limit)}'),
                          TextButton(
                            onPressed: () => _editTaxDialog(sec, used),
                            child: const Text('Edit'),
                          ),
                        ],
                      ),
                      LinearProgressIndicator(
                        value: limit > 0 ? (used / limit).clamp(0.0, 1.0) : 0,
                      ),
                    ],
                  ),
                );
              }),
            ],
          ),
        ),
        const SizedBox(height: 12),
        _sectionCard(
          title: 'Salary Day Split (50 / 20 / 20 / 10)',
          child: Column(
            children: [
              TextField(
                controller: _salaryCtrl,
                keyboardType: TextInputType.number,
                decoration:
                    const InputDecoration(labelText: 'Monthly Take-Home (₹)'),
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 8),
              ...IndiaHubService.salarySplit(salary)
                  .map((e) => _kv(e.key, _fmt(e.value))),
            ],
          ),
        ),
        const SizedBox(height: 12),
        _sectionCard(
          title: 'Warranties & Renewals (30-Day Alerts)',
          trailing: IconButton(
            icon: const Icon(Icons.add),
            onPressed: _showAddWarrantyDialog,
          ),
          child: _warranties.isEmpty
              ? const Text('No warranty or policy reminders yet.')
              : Column(
                  children: _warranties.map((w) {
                    final days = w.daysLeft(now);
                    return ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(w.item),
                      subtitle: Text(
                        '${w.category} · $days day(s) left${w.isExpiringSoon(now) ? ' (Soon!)' : ''}',
                      ),
                      trailing: IconButton(
                        icon: const Icon(Icons.delete_outline, size: 18),
                        onPressed: () async {
                          setState(() =>
                              _warranties.removeWhere((x) => x.id == w.id));
                          await _service.saveWarranties(_warranties);
                        },
                      ),
                    );
                  }).toList(),
                ),
        ),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          icon: const Icon(Icons.backup_outlined),
          label: const Text('Encrypted Backup & Air-Gap Audit (Laptop)'),
          onPressed: () => _openWebHub('/settings/local_ops'),
        ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          icon: const Icon(Icons.security),
          label: const Text('Upstream & Security Tracker (Laptop)'),
          onPressed: () => _openWebHub('/settings/upstream_security'),
        ),
      ],
    );
  }

  Widget _sectionCard({
    required String title,
    required Widget child,
    Widget? trailing,
  }) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    title,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (trailing != null) trailing,
              ],
            ),
            const SizedBox(height: 8),
            child,
          ],
        ),
      ),
    );
  }

  Widget _kv(String k, String v) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(k),
            Text(v, style: const TextStyle(fontWeight: FontWeight.w600)),
          ],
        ),
      );

  Future<void> _showAddFundDialog() async {
    final nameCtrl = TextEditingController();
    final targetCtrl = TextEditingController();
    final savedCtrl = TextEditingController(text: '0');
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Add Sinking Fund'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
                controller: nameCtrl,
                decoration: const InputDecoration(labelText: 'Goal Name')),
            TextField(
                controller: targetCtrl,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'Target (₹)')),
            TextField(
                controller: savedCtrl,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'Saved (₹)')),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () async {
              final f = MobileSinkingFund(
                id: DateTime.now().microsecondsSinceEpoch.toString(),
                name: nameCtrl.text.trim(),
                targetAmount: double.tryParse(targetCtrl.text) ?? 0,
                savedAmount: double.tryParse(savedCtrl.text) ?? 0,
                dueDate: DateTime.now().add(const Duration(days: 180)),
              );
              if (f.name.isNotEmpty && f.targetAmount > 0) {
                setState(() => _funds.add(f));
                await _service.saveFunds(_funds);
              }
              if (ctx.mounted) Navigator.pop(ctx);
            },
            child: const Text('Add'),
          ),
        ],
      ),
    );
  }

  Future<void> _showAddAssetDialog() async {
    final nameCtrl = TextEditingController();
    final principalCtrl = TextEditingController();
    final rateCtrl = TextEditingController(text: '7.0');
    String assetType = 'FD';
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: const Text('Add Fixed Income / Gold'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                  controller: nameCtrl,
                  decoration: const InputDecoration(labelText: 'Name')),
              DropdownButtonFormField<String>(
                value: assetType,
                items: const ['FD', 'RD', 'PPF', 'EPF', 'NPS', 'SGB', 'Gold']
                    .map((t) => DropdownMenuItem(value: t, child: Text(t)))
                    .toList(),
                onChanged: (v) => setLocal(() => assetType = v ?? 'FD'),
                decoration: const InputDecoration(labelText: 'Type'),
              ),
              TextField(
                  controller: principalCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'Principal (₹)')),
              TextField(
                  controller: rateCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'Annual Rate (%)')),
            ],
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancel')),
            ElevatedButton(
              onPressed: () async {
                final a = MobileFixedAsset(
                  id: DateTime.now().microsecondsSinceEpoch.toString(),
                  name: nameCtrl.text.trim(),
                  assetType: assetType,
                  principal: double.tryParse(principalCtrl.text) ?? 0,
                  annualRatePercent: double.tryParse(rateCtrl.text) ?? 0,
                  startDate: DateTime.now(),
                );
                if (a.name.isNotEmpty && a.principal > 0) {
                  setState(() => _assets.add(a));
                  await _service.saveAssets(_assets);
                }
                if (ctx.mounted) Navigator.pop(ctx);
              },
              child: const Text('Add'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showAddSplitDialog() async {
    final descCtrl = TextEditingController();
    final friendCtrl = TextEditingController();
    final shareCtrl = TextEditingController();
    final upiCtrl = TextEditingController();
    bool iOweThem = false;
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: const Text('Add Friend Split'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                  controller: descCtrl,
                  decoration: const InputDecoration(labelText: 'Expense')),
              TextField(
                  controller: friendCtrl,
                  decoration: const InputDecoration(labelText: 'Friend Name')),
              TextField(
                  controller: shareCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'Share (₹)')),
              TextField(
                  controller: upiCtrl,
                  decoration:
                      const InputDecoration(labelText: 'Friend UPI (optional)')),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('I owe them'),
                value: iOweThem,
                onChanged: (v) => setLocal(() => iOweThem = v),
              ),
            ],
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancel')),
            ElevatedButton(
              onPressed: () async {
                final s = MobileFriendSplit(
                  id: DateTime.now().microsecondsSinceEpoch.toString(),
                  description: descCtrl.text.trim(),
                  friendName: friendCtrl.text.trim(),
                  shareAmount: double.tryParse(shareCtrl.text) ?? 0,
                  iOweThem: iOweThem,
                  friendUpi: upiCtrl.text.trim().isEmpty
                      ? null
                      : upiCtrl.text.trim(),
                );
                if (s.description.isNotEmpty &&
                    s.friendName.isNotEmpty &&
                    s.shareAmount > 0) {
                  setState(() => _splits.add(s));
                  await _service.saveSplits(_splits);
                }
                if (ctx.mounted) Navigator.pop(ctx);
              },
              child: const Text('Add'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _editTaxDialog(String section, double current) async {
    final ctrl = TextEditingController(text: current.toStringAsFixed(0));
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Update $section'),
        content: TextField(
          controller: ctrl,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(labelText: 'Amount Used (₹)'),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () async {
              setState(() => _tax[section] = double.tryParse(ctrl.text) ?? 0);
              await _service.saveTaxDeductions(_tax);
              if (ctx.mounted) Navigator.pop(ctx);
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
  }

  Future<void> _showAddWarrantyDialog() async {
    final itemCtrl = TextEditingController();
    final catCtrl = TextEditingController(text: 'Insurance');
    final daysCtrl = TextEditingController(text: '365');
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Add Warranty / Renewal'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
                controller: itemCtrl,
                decoration: const InputDecoration(labelText: 'Item / Policy')),
            TextField(
                controller: catCtrl,
                decoration: const InputDecoration(labelText: 'Category')),
            TextField(
                controller: daysCtrl,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'Days until expiry')),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () async {
              final days = int.tryParse(daysCtrl.text) ?? 365;
              final w = MobileWarranty(
                id: DateTime.now().microsecondsSinceEpoch.toString(),
                item: itemCtrl.text.trim(),
                category: catCtrl.text.trim(),
                expiryDate: DateTime.now().add(Duration(days: days)),
              );
              if (w.item.isNotEmpty) {
                setState(() => _warranties.add(w));
                await _service.saveWarranties(_warranties);
              }
              if (ctx.mounted) Navigator.pop(ctx);
            },
            child: const Text('Add'),
          ),
        ],
      ),
    );
  }
}
