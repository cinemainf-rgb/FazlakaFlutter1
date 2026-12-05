import 'package:path/path.dart';
import 'package:sqflite/sqflite.dart';

class DbService {
  DbService._();
  static final DbService instance = DbService._();

  static const String _dbName = 'fazlaka_elite.db';
  static const int _dbVersion = 1;

  Database? _db;

  Future<Database> get database async {
    if (_db != null) return _db!;
    _db = await _initDb();
    return _db!;
  }

  Future<Database> _initDb() async {
    final dbPath = await getDatabasesPath();
    final fullPath = join(dbPath, _dbName);

    return openDatabase(
      fullPath,
      version: _dbVersion,
      onCreate: _onCreate,
    );
  }

  Future<void> _onCreate(Database db, int version) async {
    // 1. المحافظ الإلكترونية (مع الليمت الشهري والرصيد)
    await db.execute('''
      CREATE TABLE wallets (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL,
        phone TEXT,
        balance REAL NOT NULL DEFAULT 0,
        monthly_limit REAL NOT NULL DEFAULT 100000,
        used_in REAL NOT NULL DEFAULT 0,
        used_out REAL NOT NULL DEFAULT 0,
        reset_month TEXT NOT NULL,
        is_active INTEGER NOT NULL DEFAULT 1
      )
    ''');

    // 2. مكن الدفع الإلكتروني
    await db.execute('''
      CREATE TABLE machines (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL,
        balance REAL NOT NULL DEFAULT 0,
        is_active INTEGER NOT NULL DEFAULT 1
      )
    ''');

    // 3. المنتجات والمخزون
    await db.execute('''
      CREATE TABLE products (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL,
        category TEXT NOT NULL DEFAULT 'عام',
        cost_price REAL NOT NULL DEFAULT 0,
        sell_price REAL NOT NULL DEFAULT 0,
        stock_qty INTEGER NOT NULL DEFAULT 0,
        track_serial INTEGER NOT NULL DEFAULT 0
      )
    ''');

    // 4. سيريالات المنتجات المتاحة أو المباعة
    await db.execute('''
      CREATE TABLE product_serials (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        product_id INTEGER NOT NULL,
        serial_number TEXT NOT NULL UNIQUE,
        status TEXT NOT NULL DEFAULT 'available',
        sale_id INTEGER,
        created_at TEXT NOT NULL,
        FOREIGN KEY (product_id) REFERENCES products (id) ON DELETE CASCADE
      )
    ''');

    // 5. سجل العمليات الموحد (كروت / محافظ / مكن / منتجات / سداد ديون)
    await db.execute('''
      CREATE TABLE transactions_log (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        source_brand TEXT NOT NULL,
        tx_type TEXT NOT NULL,
        reference_id INTEGER,
        account_name TEXT,
        customer_name TEXT,
        total_amount REAL NOT NULL DEFAULT 0,
        paid_cash REAL NOT NULL DEFAULT 0,
        paid_wallet REAL NOT NULL DEFAULT 0,
        deferred_amount REAL NOT NULL DEFAULT 0,
        profit_amount REAL NOT NULL DEFAULT 0,
        notes TEXT,
        created_at TEXT NOT NULL
      )
    ''');

    // 6. سجل الديون والسداد الجزئي
    await db.execute('''
      CREATE TABLE debts (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        customer_name TEXT NOT NULL,
        phone TEXT,
        source_brand TEXT NOT NULL,
        description TEXT,
        total_debt REAL NOT NULL DEFAULT 0,
        paid_amount REAL NOT NULL DEFAULT 0,
        remaining_amount REAL NOT NULL DEFAULT 0,
        status TEXT NOT NULL DEFAULT 'open',
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      )
    ''');

    // 7. دفعات سداد الديون
    await db.execute('''
      CREATE TABLE debt_payments (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        debt_id INTEGER NOT NULL,
        amount REAL NOT NULL,
        payment_method TEXT NOT NULL DEFAULT 'cash',
        wallet_id INTEGER,
        notes TEXT,
        created_at TEXT NOT NULL,
        FOREIGN KEY (debt_id) REFERENCES debts (id) ON DELETE CASCADE
      )
    ''');

    // 8. المصروفات اليومية والشهرية
    await db.execute('''
      CREATE TABLE expenses (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        title TEXT NOT NULL,
        category TEXT NOT NULL DEFAULT 'تشغيل',
        amount REAL NOT NULL DEFAULT 0,
        paid_from TEXT NOT NULL DEFAULT 'cash',
        wallet_id INTEGER,
        notes TEXT,
        created_at TEXT NOT NULL
      )
    ''');

    // 9. التقفيلات اليومية والشهرية
    await db.execute('''
      CREATE TABLE closings (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        period_type TEXT NOT NULL,
        period_key TEXT NOT NULL UNIQUE,
        expected_cash REAL NOT NULL DEFAULT 0,
        actual_cash REAL NOT NULL DEFAULT 0,
        cash_diff REAL NOT NULL DEFAULT 0,
        total_sales REAL NOT NULL DEFAULT 0,
        total_profit REAL NOT NULL DEFAULT 0,
        total_expenses REAL NOT NULL DEFAULT 0,
        net_profit REAL NOT NULL DEFAULT 0,
        liquid_and_stock_assets REAL NOT NULL DEFAULT 0,
        receivables_assets REAL NOT NULL DEFAULT 0,
        notes TEXT,
        closed_at TEXT NOT NULL
      )
    ''');

    // إضافة ماكينة افتراضية لتسهيل البدء
    await db.insert('machines', {
      'name': 'ماكينة الدفع الرئيسية',
      'balance': 0.0,
      'is_active': 1,
    });
  }

  String _currentMonthKey() {
    final now = DateTime.now();
    return '${now.year}-${now.month.toString().padLeft(2, '0')}';
  }

  /// تصفير استخدام الشهر تلقائياً للمحافظ عند دخول شهر جديد
  Future<void> resetMonthlyLimitsIfNeeded(DatabaseExecutor exec) async {
    final currentMonth = _currentMonthKey();
    await exec.update(
      'wallets',
      {
        'used_in': 0.0,
        'used_out': 0.0,
        'reset_month': currentMonth,
      },
      where: 'reset_month != ?',
      whereArgs: [currentMonth],
    );
  }

  /// إضافة محفظة إلكترونية
  Future<int> addWallet({
    required String name,
    String? phone,
    double initialBalance = 0,
    double monthlyLimit = 100000,
  }) async {
    final db = await database;
    return db.transaction((txn) async {
      await resetMonthlyLimitsIfNeeded(txn);
      return txn.insert('wallets', {
        'name': name.trim(),
        'phone': phone?.trim(),
        'balance': initialBalance,
        'monthly_limit': monthlyLimit,
        'used_in': 0.0,
        'used_out': 0.0,
        'reset_month': _currentMonthKey(),
        'is_active': 1,
      });
    });
  }

  /// تسجيل عملية محفظة (وارد / صادر) مع دعم الدفع الجزئي أو الآجل والربح
  Future<void> recordWalletOperation({
    required int walletId,
    required String direction, // 'in' or 'out'
    required double amount,
    double commissionOrProfit = 0,
    double paidCash = 0,
    double deferredAmount = 0,
    String? customerName,
    String? notes,
  }) async {
    final db = await database;
    final nowIso = DateTime.now().toIso8601String();

    await db.transaction((txn) async {
      await resetMonthlyLimitsIfNeeded(txn);

      final rows = await txn.query(
        'wallets',
        where: 'id = ? AND is_active = 1',
        whereArgs: [walletId],
      );
      if (rows.isEmpty) {
        throw Exception('المحفظة غير موجودة أو غير مفعلة');
      }

      final wallet = rows.first;
      final walletName = wallet['name'] as String;
      final currentBalance = (wallet['balance'] as num).toDouble();
      final usedIn = (wallet['used_in'] as num).toDouble();
      final usedOut = (wallet['used_out'] as num).toDouble();

      double nextBalance = currentBalance;
      double nextUsedIn = usedIn;
      double nextUsedOut = usedOut;

      if (direction == 'in') {
        // استلام على المحفظة: رصيد المحفظة يزيد
        nextBalance += amount;
        nextUsedIn += amount;
      } else if (direction == 'out') {
        // تحويل/سحب من المحفظة: رصيد المحفظة يقل
        if (currentBalance < amount) {
          throw Exception('رصيد المحفظة غير كافٍ');
        }
        nextBalance -= amount;
        nextUsedOut += amount;
      } else {
        throw Exception('نوع عملية المحفظة غير صالح');
      }

      await txn.update(
        'wallets',
        {
          'balance': nextBalance,
          'used_in': nextUsedIn,
          'used_out': nextUsedOut,
        },
        where: 'id = ?',
        whereArgs: [walletId],
      );

      final totalPaid = paidCash + commissionOrProfit;
      final effectiveDeferred =
          deferredAmount > 0 ? deferredAmount : (amount - totalPaid > 0 ? amount - totalPaid : 0.0);

      if (effectiveDeferred > 0) {
        await txn.insert('debts', {
          'customer_name': (customerName == null || customerName.trim().isEmpty)
              ? 'عميل محفظة'
              : customerName.trim(),
          'phone': wallet['phone'],
          'source_brand': 'FAZLAKA PAY',
          'description': 'عملية محفظة ($walletName) - $direction',
          'total_debt': effectiveDeferred,
          'paid_amount': 0.0,
          'remaining_amount': effectiveDeferred,
          'status': 'open',
          'created_at': nowIso,
          'updated_at': nowIso,
        });
      }

      await txn.insert('transactions_log', {
        'source_brand': 'FAZLAKA PAY',
        'tx_type': 'wallet_$direction',
        'reference_id': walletId,
        'account_name': walletName,
        'customer_name': customerName,
        'total_amount': amount,
        'paid_cash': paidCash,
        'paid_wallet': direction == 'in' ? amount : 0.0,
        'deferred_amount': effectiveDeferred,
        'profit_amount': commissionOrProfit,
        'notes': notes,
        'created_at': nowIso,
      });
    });
  }

  /// تسجيل عملية ماكينة دفع (شحن رصيد / سداد فاتورة / ربح)
  Future<void> recordMachineOperation({
    required int machineId,
    required String txType, // 'topup' or 'service_sale'
    required double amount,
    double profitAmount = 0,
    double paidCash = 0,
    double deferredAmount = 0,
    String? customerName,
    String? notes,
  }) async {
    final db = await database;
    final nowIso = DateTime.now().toIso8601String();

    await db.transaction((txn) async {
      final rows = await txn.query(
        'machines',
        where: 'id = ? AND is_active = 1',
        whereArgs: [machineId],
      );
      if (rows.isEmpty) {
        throw Exception('الماكينة غير موجودة');
      }

      final machine = rows.first;
      final machineName = machine['name'] as String;
      final currentBalance = (machine['balance'] as num).toDouble();

      double nextBalance = currentBalance;
      if (txType == 'topup') {
        nextBalance += amount;
      } else {
        if (currentBalance < amount) {
          throw Exception('رصيد الماكينة غير كافٍ');
        }
        nextBalance -= amount;
      }

      await txn.update(
        'machines',
        {'balance': nextBalance},
        where: 'id = ?',
        whereArgs: [machineId],
      );

      final effectiveDeferred = deferredAmount > 0 ? deferredAmount : 0.0;
      if (effectiveDeferred > 0) {
        await txn.insert('debts', {
          'customer_name': (customerName == null || customerName.trim().isEmpty)
              ? 'عميل مكن'
              : customerName.trim(),
          'phone': null,
          'source_brand': 'FAZLAKA PAY',
          'description': 'عملية مكن ($machineName)',
          'total_debt': effectiveDeferred,
          'paid_amount': 0.0,
          'remaining_amount': effectiveDeferred,
          'status': 'open',
          'created_at': nowIso,
          'updated_at': nowIso,
        });
      }

      await txn.insert('transactions_log', {
        'source_brand': 'FAZLAKA PAY',
        'tx_type': 'machine_$txType',
        'reference_id': machineId,
        'account_name': machineName,
        'customer_name': customerName,
        'total_amount': amount,
        'paid_cash': paidCash,
        'paid_wallet': 0.0,
        'deferred_amount': effectiveDeferred,
        'profit_amount': profitAmount,
        'notes': notes,
        'created_at': nowIso,
      });
    });
  }

  /// بيع منتج مع دعم السيريال والدفع الجزئي/الآجل وحساب الربح
  Future<int> recordProductSale({
    required int productId,
    required int quantity,
    double? customUnitPrice,
    double paidCash = 0,
    double paidWallet = 0,
    int? walletId,
    double deferredAmount = 0,
    String? serialNumber,
    String? customerName,
    String? notes,
  }) async {
    if (quantity <= 0) {
      throw Exception('الكمية يجب أن تكون أكبر من صفر');
    }

    final db = await database;
    final nowIso = DateTime.now().toIso8601String();

    return db.transaction((txn) async {
      final prodRows = await txn.query(
        'products',
        where: 'id = ?',
        whereArgs: [productId],
      );
      if (prodRows.isEmpty) {
        throw Exception('الصنف غير موجود');
      }

      final prod = prodRows.first;
      final prodName = prod['name'] as String;
      final costPrice = (prod['cost_price'] as num).toDouble();
      final sellPrice = customUnitPrice ?? (prod['sell_price'] as num).toDouble();
      final currentStock = (prod['stock_qty'] as num).toInt();
      final trackSerial = (prod['track_serial'] as num).toInt() == 1;

      if (currentStock < quantity) {
        throw Exception('الكمية المتاحة في المخزن غير كافية');
      }

      if (trackSerial && (serialNumber == null || serialNumber.trim().isEmpty)) {
        throw Exception('هذا الصنف يتطلب إدخال رقم سيريال');
      }

      if (serialNumber != null && serialNumber.trim().isNotEmpty) {
        final sRows = await txn.query(
          'product_serials',
          where: 'product_id = ? AND serial_number = ? AND status = ?',
          whereArgs: [productId, serialNumber.trim(), 'available'],
        );
        if (sRows.isEmpty) {
          throw Exception('السيريال غير متاح أو تم بيعه مسبقاً');
        }
      }

      final totalAmount = sellPrice * quantity;
      final totalCost = costPrice * quantity;
      final profitAmount = totalAmount - totalCost;

      final calculatedDeferred = deferredAmount > 0
          ? deferredAmount
          : ((totalAmount - (paidCash + paidWallet)) > 0
              ? (totalAmount - (paidCash + paidWallet))
              : 0.0);

      if (paidWallet > 0 && walletId != null) {
        await resetMonthlyLimitsIfNeeded(txn);
        final wRows = await txn.query('wallets', where: 'id = ?', whereArgs: [walletId]);
        if (wRows.isNotEmpty) {
          final wBal = (wRows.first['balance'] as num).toDouble();
          final wIn = (wRows.first['used_in'] as num).toDouble();
          await txn.update(
            'wallets',
            {
              'balance': wBal + paidWallet,
              'used_in': wIn + paidWallet,
            },
            where: 'id = ?',
            whereArgs: [walletId],
          );
        }
      }

      await txn.update(
        'products',
        {'stock_qty': currentStock - quantity},
        where: 'id = ?',
        whereArgs: [productId],
      );

      final txId = await txn.insert('transactions_log', {
        'source_brand': 'FAZLAKA CENTER',
        'tx_type': 'product_sale',
        'reference_id': productId,
        'account_name': prodName,
        'customer_name': customerName,
        'total_amount': totalAmount,
        'paid_cash': paidCash,
        'paid_wallet': paidWallet,
        'deferred_amount': calculatedDeferred,
        'profit_amount': profitAmount,
        'notes': serialNumber != null && serialNumber.trim().isNotEmpty
            ? 'SN: ${serialNumber.trim()}${notes != null ? ' | $notes' : ''}'
            : notes,
        'created_at': nowIso,
      });

      if (serialNumber != null && serialNumber.trim().isNotEmpty) {
        await txn.update(
          'product_serials',
          {
            'status': 'sold',
            'sale_id': txId,
          },
          where: 'product_id = ? AND serial_number = ?',
          whereArgs: [productId, serialNumber.trim()],
        );
      }

      if (calculatedDeferred > 0) {
        await txn.insert('debts', {
          'customer_name': (customerName == null || customerName.trim().isEmpty)
              ? 'عميل نقطة بيع'
              : customerName.trim(),
          'phone': null,
          'source_brand': 'FAZLAKA CENTER',
          'description': 'فاتورة: $prodName (x$quantity)',
          'total_debt': calculatedDeferred,
          'paid_amount': 0.0,
          'remaining_amount': calculatedDeferred,
          'status': 'open',
          'created_at': nowIso,
          'updated_at': nowIso,
        });
      }

      return txId;
    });
  }

  /// تسجيل بيع كارت ميكروتك (FAZLAKA WIFI)
  Future<void> recordWifiCardSale({
    required String cardCode,
    required double price,
    double cost = 0,
    double paidCash = 0,
    double deferredAmount = 0,
    String? customerName,
  }) async {
    final db = await database;
    final nowIso = DateTime.now().toIso8601String();
    final profit = price - cost;

    await db.transaction((txn) async {
      final effectiveDeferred = deferredAmount > 0 ? deferredAmount : 0.0;

      if (effectiveDeferred > 0) {
        await txn.insert('debts', {
          'customer_name': (customerName == null || customerName.trim().isEmpty)
              ? 'عميل كارت'
              : customerName.trim(),
          'phone': null,
          'source_brand': 'FAZLAKA WIFI',
          'description': 'كارت ميكروتك 2 جيجا: $cardCode',
          'total_debt': effectiveDeferred,
          'paid_amount': 0.0,
          'remaining_amount': effectiveDeferred,
          'status': 'open',
          'created_at': nowIso,
          'updated_at': nowIso,
        });
      }

      await txn.insert('transactions_log', {
        'source_brand': 'FAZLAKA WIFI',
        'tx_type': 'wifi_card',
        'reference_id': null,
        'account_name': 'باقة 2 جيجا',
        'customer_name': customerName,
        'total_amount': price,
        'paid_cash': paidCash,
        'paid_wallet': 0.0,
        'deferred_amount': effectiveDeferred,
        'profit_amount': profit,
        'notes': 'كارت: $cardCode',
        'created_at': nowIso,
      });
    });
  }

  /// تحصيل دفعة (جزئية أو كاملة) من دين قائم
  Future<void> collectDebtPayment({
    required int debtId,
    required double amount,
    String paymentMethod = 'cash',
    int? walletId,
    String? notes,
  }) async {
    if (amount <= 0) {
      throw Exception('قيمة الدفعة يجب أن تكون أكبر من صفر');
    }

    final db = await database;
    final nowIso = DateTime.now().toIso8601String();

    await db.transaction((txn) async {
      final rows = await txn.query('debts', where: 'id = ?', whereArgs: [debtId]);
      if (rows.isEmpty) {
        throw Exception('سجل الدين غير موجود');
      }

      final debt = rows.first;
      final remaining = (debt['remaining_amount'] as num).toDouble();
      final paidSoFar = (debt['paid_amount'] as num).toDouble();

      if (amount > remaining) {
        throw Exception('المبلغ المدفوع أكبر من المتبقي على العميل');
      }

      final newRemaining = remaining - amount;
      final newPaid = paidSoFar + amount;
      final newStatus = newRemaining <= 0.0001 ? 'settled' : 'open';

      await txn.update(
        'debts',
        {
          'paid_amount': newPaid,
          'remaining_amount': newRemaining < 0 ? 0.0 : newRemaining,
          'status': newStatus,
          'updated_at': nowIso,
        },
        where: 'id = ?',
        whereArgs: [debtId],
      );

      await txn.insert('debt_payments', {
        'debt_id': debtId,
        'amount': amount,
        'payment_method': paymentMethod,
        'wallet_id': walletId,
        'notes': notes,
        'created_at': nowIso,
      });

      if (paymentMethod == 'wallet' && walletId != null) {
        await resetMonthlyLimitsIfNeeded(txn);
        final wRows = await txn.query('wallets', where: 'id = ?', whereArgs: [walletId]);
        if (wRows.isNotEmpty) {
          final wBal = (wRows.first['balance'] as num).toDouble();
          final wIn = (wRows.first['used_in'] as num).toDouble();
          await txn.update(
            'wallets',
            {
              'balance': wBal + amount,
              'used_in': wIn + amount,
            },
            where: 'id = ?',
            whereArgs: [walletId],
          );
        }
      }

      await txn.insert('transactions_log', {
        'source_brand': debt['source_brand'] as String,
        'tx_type': 'debt_collection',
        'reference_id': debtId,
        'account_name': debt['customer_name'] as String,
        'customer_name': debt['customer_name'] as String,
        'total_amount': amount,
        'paid_cash': paymentMethod == 'cash' ? amount : 0.0,
        'paid_wallet': paymentMethod == 'wallet' ? amount : 0.0,
        'deferred_amount': 0.0,
        'profit_amount': 0.0,
        'notes': notes ?? 'سداد دفعة دين',
        'created_at': nowIso,
      });
    });
  }

  /// إضافة مصروف
  Future<int> addExpense({
    required String title,
    required double amount,
    String category = 'تشغيل',
    String paidFrom = 'cash',
    int? walletId,
    String? notes,
  }) async {
    final db = await database;
    final nowIso = DateTime.now().toIso8601String();

    return db.transaction((txn) async {
      if (paidFrom == 'wallet' && walletId != null) {
        await resetMonthlyLimitsIfNeeded(txn);
        final wRows = await txn.query('wallets', where: 'id = ?', whereArgs: [walletId]);
        if (wRows.isNotEmpty) {
          final wBal = (wRows.first['balance'] as num).toDouble();
          final wOut = (wRows.first['used_out'] as num).toDouble();
          if (wBal < amount) {
            throw Exception('رصيد المحفظة غير كافٍ للمصروف');
          }
          await txn.update(
            'wallets',
            {
              'balance': wBal - amount,
              'used_out': wOut + amount,
            },
            where: 'id = ?',
            whereArgs: [walletId],
          );
        }
      }

      return txn.insert('expenses', {
        'title': title.trim(),
        'category': category.trim(),
        'amount': amount,
        'paid_from': paidFrom,
        'wallet_id': walletId,
        'notes': notes,
        'created_at': nowIso,
      });
    });
  }

  /// حساب ملخص الأصول والأرباح الحالية
  Future> getFinancialSummary({double drawerCash = 0}) async {
    final db = await database;
    await resetMonthlyLimitsIfNeeded(db);

    final walletRes = await db.rawQuery(
      'SELECT COALESCE(SUM(balance), 0) AS total FROM wallets WHERE is_active = 1',
    );
    final machineRes = await db.rawQuery(
      'SELECT COALESCE(SUM(balance), 0) AS total FROM machines WHERE is_active = 1',
    );
    final stockRes = await db.rawQuery(
      'SELECT COALESCE(SUM(cost_price * stock_qty), 0) AS total FROM products',
    );
    final debtRes = await db.rawQuery(
      'SELECT COALESCE(SUM(remaining_amount), 0) AS total FROM debts WHERE status = ?',
      ['open'],
    );
    final profitRes = await db.rawQuery(
      'SELECT COALESCE(SUM(profit_amount), 0) AS total FROM transactions_log',
    );
    final expenseRes = await db.rawQuery(
      'SELECT COALESCE(SUM(amount), 0) AS total FROM expenses',
    );

    final walletsTotal = ((walletRes.first['total'] as num?) ?? 0).toDouble();
    final machinesTotal = ((machineRes.first['total'] as num?) ?? 0).toDouble();
    final stockCostTotal = ((stockRes.first['total'] as num?) ?? 0).toDouble();
    final receivablesTotal = ((debtRes.first['total'] as num?) ?? 0).toDouble();
    final grossProfit = ((profitRes.first['total'] as num?) ?? 0).toDouble();
    final expensesTotal = ((expenseRes.first['total'] as num?) ?? 0).toDouble();

    final liquidAndStock = drawerCash + walletsTotal + machinesTotal + stockCostTotal;
    final netProfit = grossProfit - expensesTotal;
    final totalAssets = liquidAndStock + receivablesTotal;

    return {
      'drawer_cash': drawerCash,
      'wallets_balance': walletsTotal,
      'machines_balance': machinesTotal,
      'stock_cost_value': stockCostTotal,
      'liquid_and_stock': liquidAndStock,
      'receivables': receivablesTotal,
      'total_assets': totalAssets,
      'gross_profit': grossProfit,
      'expenses': expensesTotal,
      'net_profit': netProfit,
    };
  }

  /// حفظ تقفيل يومي أو شهري
  Future<int> saveClosing({
    required String periodType, // 'daily' or 'monthly'
    required String periodKey,
    required double expectedCash,
    required double actualCash,
    double drawerCash = 0,
    String? notes,
  }) async {
    final db = await database;
    final summary = await getFinancialSummary(drawerCash: drawerCash);

    final txRes = await db.rawQuery(
      'SELECT COALESCE(SUM(total_amount), 0) AS total_sales, COALESCE(SUM(profit_amount), 0) AS total_profit FROM transactions_log',
    );
    final totalSales = ((txRes.first['total_sales'] as num?) ?? 0).toDouble();
    final totalProfit = ((txRes.first['total_profit'] as num?) ?? 0).toDouble();
    final totalExpenses = summary['expenses'] ?? 0.0;
    final netProfit = totalProfit - totalExpenses;
    final cashDiff = actualCash - expectedCash;

    return db.insert(
      'closings',
      {
        'period_type': periodType,
        'period_key': periodKey,
        'expected_cash': expectedCash,
        'actual_cash': actualCash,
        'cash_diff': cashDiff,
        'total_sales': totalSales,
        'total_profit': totalProfit,
        'total_expenses': totalExpenses,
        'net_profit': netProfit,
        'liquid_and_stock_assets': summary['liquid_and_stock'] ?? 0.0,
        'receivables_assets': summary['receivables'] ?? 0.0,
        'notes': notes,
        'closed_at': DateTime.now().toIso8601String(),
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }
}
