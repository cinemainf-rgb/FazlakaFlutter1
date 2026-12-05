import 'package:flutter/material.dart';
import 'db_service.dart';
import 'main.dart';
import 'print_service.dart';

class PosScreen extends StatefulWidget {
  const PosScreen({super.key});

  @override
  State<PosScreen> createState() => _PosScreenState();
}

class _PosScreenState extends State<PosScreen> {
  final PrintService _printService = PrintService();

  List> _products = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _loadProducts();
  }

  Future<void> _loadProducts() async {
    setState(() => _loading = true);
    final db = await DbService.instance.database;
    final items = await db.query('products', orderBy: 'id DESC');
    if (!mounted) return;
    setState(() {
      _products = items;
      _loading = false;
    });
  }

  Future<void> _showAddProductDialog() async {
    final nameCtrl = TextEditingController();
    final catCtrl = TextEditingController(text: 'إكسسوارات');
    final costCtrl = TextEditingController();
    final sellCtrl = TextEditingController();
    final qtyCtrl = TextEditingController(text: '1');
    final serialsCtrl = TextEditingController();
    bool trackSerial = false;

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            title: const Text('إضافة صنف للمخزون'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: nameCtrl,
                    decoration: const InputDecoration(labelText: 'اسم الصنف'),
                  ),
                  TextField(
                    controller: catCtrl,
                    decoration: const InputDecoration(labelText: 'التصنيف'),
                  ),
                  TextField(
                    controller: costCtrl,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(labelText: 'سعر التكلفة (ج.م)'),
                  ),
                  TextField(
                    controller: sellCtrl,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(labelText: 'سعر البيع (ج.م)'),
                  ),
                  TextField(
                    controller: qtyCtrl,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: 'الكمية'),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('تتبع رقم سيريال'),
                    value: trackSerial,
                    onChanged: (v) => setLocal(() => trackSerial = v),
                  ),
                  if (trackSerial)
                    TextField(
                      controller: serialsCtrl,
                      maxLines: 3,
                      decoration: const InputDecoration(
                        labelText: 'السيريالات (افصل بينها بفاصلة أو سطر جديد)',
                      ),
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
      ),
    );

    if (ok == true && nameCtrl.text.trim().isNotEmpty) {
      final db = await DbService.instance.database;
      final cost = double.tryParse(costCtrl.text.trim()) ?? 0;
      final sell = double.tryParse(sellCtrl.text.trim()) ?? 0;
      final qty = int.tryParse(qtyCtrl.text.trim()) ?? 0;
      final nowIso = DateTime.now().toIso8601String();

      await db.transaction((txn) async {
        final serialList = serialsCtrl.text
            .split(RegExp(r'[\n,،]'))
            .map((e) => e.trim())
            .where((e) => e.isNotEmpty)
            .toList();

        final effectiveQty = (trackSerial && serialList.isNotEmpty) ? serialList.length : qty;

        final prodId = await txn.insert('products', {
          'name': nameCtrl.text.trim(),
          'category': catCtrl.text.trim().isEmpty ? 'عام' : catCtrl.text.trim(),
          'cost_price': cost,
          'sell_price': sell,
          'stock_qty': effectiveQty,
          'track_serial': trackSerial ? 1 : 0,
        });

        for (final sn in serialList) {
          await txn.insert(
            'product_serials',
            {
              'product_id': prodId,
              'serial_number': sn,
              'status': 'available',
              'created_at': nowIso,
            },
            conflictAlgorithm: ConflictAlgorithm.ignore,
          );
        }
      });

      await _loadProducts();
    }
  }

  Future<void> _showSellProductDialog(Map<String, dynamic> product) async {
    final unitSell = (product['sell_price'] as num).toDouble();
    final trackSerial = (product['track_serial'] as num).toInt() == 1;

    final qtyCtrl = TextEditingController(text: '1');
    final paidCashCtrl = TextEditingController(text: unitSell.toStringAsFixed(2));
    final serialCtrl = TextEditingController();
    final customerCtrl = TextEditingController();

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: Text('بيع: ${product['name']}'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('سعر الوحدة: ${unitSell.toStringAsFixed(2)} ج.م | المتاح: ${product['stock_qty']}'),
                TextField(
                  controller: qtyCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'الكمية'),
                ),
                TextField(
                  controller: paidCashCtrl,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(
                    labelText: 'المدفوع نقدي (أقل من الإجمالي = آجل)',
                  ),
                ),
                if (trackSerial)
                  TextField(
                    controller: serialCtrl,
                    decoration: const InputDecoration(labelText: 'رقم السيريال'),
                  ),
                TextField(
                  controller: customerCtrl,
                  decoration: const InputDecoration(labelText: 'اسم العميل (اختياري)'),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('إتمام وطباعة')),
          ],
        ),
      ),
    );

    if (ok == true) {
      final qty = int.tryParse(qtyCtrl.text.trim()) ?? 1;
      final total = unitSell * qty;
      final paidCash = double.tryParse(paidCashCtrl.text.trim()) ?? total;
      final deferred = (total - paidCash) > 0 ? (total - paidCash) : 0.0;

      try {
        await DbService.instance.recordProductSale(
          productId: product['id'] as int,
          quantity: qty,
          customUnitPrice: unitSell,
          paidCash: paidCash,
          deferredAmount: deferred,
          serialNumber: serialCtrl.text.trim().isEmpty ? null : serialCtrl.text.trim(),
          customerName: customerCtrl.text.trim().isEmpty ? null : customerCtrl.text.trim(),
        );

        final png = await _printService.buildReceiptImage(
          brand: PrintBrand.center,
          operationTitle: 'فاتورة بيع منتجات',
          accountOrItem: '${product['name']} (x$qty)',
          totalAmount: '${total.toStringAsFixed(2)} ج.م',
          paidSummary: 'نقدي: ${paidCash.toStringAsFixed(2)} ج.م',
          remainingAmount: '${deferred.toStringAsFixed(2)} ج.م',
          extraNote: serialCtrl.text.trim().isNotEmpty ? 'SN: ${serialCtrl.text.trim()}' : null,
        );
        final rawEscPos = _printService.encodeRasterEscPos(png);
        await _loadProducts();

        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('تم البيع وتجهيز إيصال FAZLAKA CENTER (${rawEscPos.length} بايت)'),
          ),
        );
      } catch (e) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('FAZLAKA CENTER — المنتجات'),
        actions: [
          IconButton(
            tooltip: 'إضافة صنف',
            icon: const Icon(Icons.add_box),
            onPressed: _showAddProductDialog,
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _loadProducts,
              child: _products.isEmpty
                  ? ListView(
                      children: const [
                        Padding(
                          padding: EdgeInsets.all(24),
                          child: Center(
                            child: Text('لا توجد أصناف في المخزن بعد — اضغط أيقونة الإضافة بالأعلى.'),
                          ),
                        ),
                      ],
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.all(14),
                      itemCount: _products.length,
                      itemBuilder: (context, idx) {
                        final item = _products[idx];
                        final sell = (item['sell_price'] as num).toDouble();
                        final qty = (item['stock_qty'] as num).toInt();
                        final hasSerial = (item['track_serial'] as num).toInt() == 1;

                        return Card(
                          child: ListTile(
                            leading: const Icon(Icons.inventory_2, color: FazlakaColors.gold),
                            title: Text(item['name'].toString()),
                            subtitle: Text(
                              'السعر: ${sell.toStringAsFixed(2)} ج.م | الكمية: $qty${hasSerial ? ' | سيريال' : ''}',
                            ),
                            trailing: const Icon(Icons.point_of_sale),
                            onTap: () => _showSellProductDialog(item),
                          ),
                        );
                      },
                    ),
            ),
    );
  }
}
