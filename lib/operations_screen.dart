import 'package:flutter/material.dart';
import 'db_service.dart';
import 'main.dart';
import 'print_service.dart';

class OperationsScreen extends StatefulWidget {
  const OperationsScreen({super.key});

  @override
  State<OperationsScreen> createState() => _OperationsScreenState();
}

class _OperationsScreenState extends State<OperationsScreen> {
  final PrintService _printService = PrintService();

  List> _wallets = [];
  List> _machines = [];
  List> _openDebts = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _loadAll();
  }

  Future<void> _loadAll() async {
    setState(() => _loading = true);
    final db = await DbService.instance.database;
    await DbService.instance.resetMonthlyLimitsIfNeeded(db);

    final wallets = await db.query('wallets', where: 'is_active = 1', orderBy: 'id DESC');
    final machines = await db.query('machines', where: 'is_active = 1', orderBy: 'id DESC');
    final debts = await db.query(
      'debts',
      where: 'status = ? AND remaining_amount > 0',
      whereArgs: ['open'],
      orderBy: 'id DESC',
    );

    if (!mounted) return;
    setState(() {
      _wallets = wallets;
      _machines = machines;
      _openDebts = debts;
      _loading = false;
    });
  }

  Future<void> _showAddWalletDialog() async {
    final nameCtrl = TextEditingController();
    final phoneCtrl = TextEditingController();
    final balCtrl = TextEditingController(text: '0');
    final limitCtrl = TextEditingController(text: '100000');

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('إضافة محفظة إلكترونية'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: nameCtrl,
                  decoration: const InputDecoration(labelText: 'اسم المحفظة (مثال: فودافون كاش)'),
                ),
                TextField(
                  controller: phoneCtrl,
                  keyboardType: TextInputType.phone,
                  decoration: const InputDecoration(labelText: 'رقم المحفظة'),
                ),
                TextField(
                  controller: balCtrl,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(labelText: 'الرصيد الافتتاحي (ج.م)'),
                ),
                TextField(
                  controller: limitCtrl,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(labelText: 'الليمت الشهري (ج.م)'),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('حفظ')),
          ],
        ),
      ),
    );

    if (ok == true && nameCtrl.text.trim().isNotEmpty) {
      await DbService.instance.addWallet(
        name: nameCtrl.text.trim(),
        phone: phoneCtrl.text.trim(),
        initialBalance: double.tryParse(balCtrl.text.trim()) ?? 0,
        monthlyLimit: double.tryParse(limitCtrl.text.trim()) ?? 100000,
      );
      await _loadAll();
    }
  }

  Future<void> _showWalletTxDialog(Map<String, dynamic> wallet) async {
    String direction = 'out';
    final amountCtrl = TextEditingController();
    final profitCtrl = TextEditingController(text: '0');
    final paidCashCtrl = TextEditingController();
    final customerCtrl = TextEditingController();

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            title: Text('عملية على ${wallet['name']}'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  DropdownButtonFormField<String>(
                    value: direction,
                    decoration: const InputDecoration(labelText: 'نوع العملية'),
                    items: const [
                      DropdownMenuItem(value: 'out', child: Text('صادر / تحويل من المحفظة')),
                      DropdownMenuItem(value: 'in', child: Text('وارد / استلام على المحفظة')),
                    ],
                    onChanged: (v) {
                      if (v != null) setLocal(() => direction = v);
                    },
                  ),
                  TextField(
                    controller: amountCtrl,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(labelText: 'قيمة العملية (ج.م)'),
                  ),
                  TextField(
                    controller: profitCtrl,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(labelText: 'الربح / العمولة (ج.م)'),
                  ),
                  TextField(
                    controller: paidCashCtrl,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(
                      labelText: 'المدفوع نقدي (اتركه أقل لو في آجل)',
                    ),
                  ),
                  TextField(
                    controller: customerCtrl,
                    decoration: const InputDecoration(labelText: 'اسم العميل (للدين أو الإيصال)'),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
              FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('تنفيذ وطباعة')),
            ],
          ),
        ),
      ),
    );

    if (ok == true) {
      final amount = double.tryParse(amountCtrl.text.trim()) ?? 0;
      if (amount <= 0) return;

      final profit = double.tryParse(profitCtrl.text.trim()) ?? 0;
      final paidCash = paidCashCtrl.text.trim().isEmpty
          ? amount
          : (double.tryParse(paidCashCtrl.text.trim()) ?? 0);
      final deferred = (amount - paidCash) > 0 ? (amount - paidCash) : 0.0;

      try {
        await DbService.instance.recordWalletOperation(
          walletId: wallet['id'] as int,
          direction: direction,
          amount: amount,
          commissionOrProfit: profit,
          paidCash: paidCash,
          deferredAmount: deferred,
          customerName: customerCtrl.text.trim().isEmpty ? null : customerCtrl.text.trim(),
        );

        final png = await _printService.buildReceiptImage(
          brand: PrintBrand.pay,
          operationTitle: direction == 'out' ? 'تحويل محفظة (صادر)' : 'استلام محفظة (وارد)',
          accountOrItem: 'المحفظة: ${wallet['name']}',
          totalAmount: '${amount.toStringAsFixed(2)} ج.م',
          paidSummary: 'نقدي: ${paidCash.toStringAsFixed(2)} ج.م',
          remainingAmount: '${deferred.toStringAsFixed(2)} ج.م',
        );
        final rawEscPos = _printService.encodeRasterEscPos(png);
        await _loadAll();

        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('تم تسجيل العملية وتجهيز إيصال FAZLAKA PAY (${rawEscPos.length} بايت)'),
          ),
        );
      } catch (e) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.toString())),
        );
      }
    }
  }

  Future<void> _showCollectDebtDialog(Map<String, dynamic> debt) async {
    final remaining = (debt['remaining_amount'] as num).toDouble();
    final payCtrl = TextEditingController(text: remaining.toStringAsFixed(2));

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: Text('سداد دين: ${debt['customer_name']}'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('المتبقي حالياً: ${remaining.toStringAsFixed(2)} ج.م'),
              const SizedBox(height: 8),
              TextField(
                controller: payCtrl,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(labelText: 'قيمة الدفعة المسددة (ج.م)'),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('تأكيد السداد')),
          ],
        ),
      ),
    );

    if (ok == true) {
      final amount = double.tryParse(payCtrl.text.trim()) ?? 0;
      if (amount <= 0) return;
      try {
        await DbService.instance.collectDebtPayment(
          debtId: debt['id'] as int,
          amount: amount,
          paymentMethod: 'cash',
        );
        await _loadAll();
      } catch (e) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
      }
    }
  }

  Future<void> _runDailyClosing() async {
    final now = DateTime.now();
    final key =
        '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
    final summary = await DbService.instance.getFinancialSummary();
    final expected = summary['liquid_and_stock'] ?? 0;

    await DbService.instance.saveClosing(
      periodType: 'daily',
      periodKey: key,
      expectedCash: expected,
      actualCash: expected,
      notes: 'تقفيل يومي تلقائي',
    );

    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('تم حفظ التقفيل اليومي لتاريخ $key')),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('المحافظ والمكن والديون'),
        actions: [
          IconButton(
            tooltip: 'تقفيل يومي',
            icon: const Icon(Icons.fact_check),
            onPressed: _runDailyClosing,
          ),
          IconButton(
            tooltip: 'إضافة محفظة',
            icon: const Icon(Icons.add_card),
            onPressed: _showAddWalletDialog,
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _loadAll,
              child: ListView(
                padding: const EdgeInsets.all(14),
                children: [
                  const Text(
                    'المحافظ الإلكترونية',
                    style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 8),
                  if (_wallets.isEmpty)
                    const Card(
                      child: Padding(
                        padding: EdgeInsets.all(14),
                        child: Text('لا توجد محافظ مسجلة بعد — اضغط أيقونة الإضافة بالأعلى.'),
                      ),
                    )
                  else
                    ..._wallets.map((w) {
                      final bal = (w['balance'] as num).toDouble();
                      final usedOut = (w['used_out'] as num).toDouble();
                      final limit = (w['monthly_limit'] as num).toDouble();
                      return Card(
                        child: ListTile(
                          leading: const Icon(Icons.account_balance_wallet, color: FazlakaColors.gold),
                          title: Text('${w['name']} ${w['phone'] != null && w['phone'].toString().isNotEmpty ? '(${w['phone']})' : ''}'),
                          subtitle: Text(
                            'الرصيد: ${bal.toStringAsFixed(2)} ج.م | صادر الشهر: ${usedOut.toStringAsFixed(0)} / ${limit.toStringAsFixed(0)}',
                          ),
                          trailing: const Icon(Icons.swap_horiz),
                          onTap: () => _showWalletTxDialog(w),
                        ),
                      );
                    }),
                  const SizedBox(height: 16),
                  const Text(
                    'مكن الدفع الإلكتروني',
                    style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 8),
                  ..._machines.map((m) {
                    final bal = (m['balance'] as num).toDouble();
                    return Card(
                      child: ListTile(
                        leading: const Icon(Icons.point_of_sale, color: FazlakaColors.gold),
                        title: Text(m['name'].toString()),
                        subtitle: Text('رصيد الماكينة: ${bal.toStringAsFixed(2)} ج.م'),
                      ),
                    );
                  }),
                  const SizedBox(height: 16),
                  const Text(
                    'الديون المفتوحة والسداد الجزئي',
                    style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 8),
                  if (_openDebts.isEmpty)
                    const Card(
                      child: Padding(
                        padding: EdgeInsets.all(14),
                        child: Text('لا توجد ديون مفتوحة حالياً.'),
                      ),
                    )
                  else
                    ..._openDebts.map((d) {
                      final rem = (d['remaining_amount'] as num).toDouble();
                      return Card(
                        child: ListTile(
                          leading: const Icon(Icons.person_pin, color: Colors.amber),
                          title: Text('${d['customer_name']} (${d['source_brand']})'),
                          subtitle: Text(
                            'المتبقي: ${rem.toStringAsFixed(2)} ج.م${d['description'] != null ? ' — ${d['description']}' : ''}',
                          ),
                          trailing: TextButton(
                            onPressed: () => _showCollectDebtDialog(d),
                            child: const Text('سداد'),
                          ),
                        ),
                      );
                    }),
                ],
              ),
            ),
    );
  }
}
