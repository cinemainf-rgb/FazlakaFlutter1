import 'operations_screen.dart';
import 'package:flutter/material.dart';
import 'package:local_auth/local_auth.dart';
import 'db_service.dart';
import 'mikrotik_service.dart';
import 'print_service.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const FazlakaEliteApp());
}

class FazlakaColors {
  static const Color petrolDark = Color(0xFF06282D);
  static const Color petrolMid = Color(0xFF0C3F47);
  static const Color petrolLightSurface = Color(0xFFF3F8F8);
  static const Color petrolLightCard = Color(0xFFFFFFFF);
  static const Color gold = Color(0xFFD4AF37);
  static const Color goldBright = Color(0xFFE5C158);
}

class FazlakaEliteApp extends StatefulWidget {
  const FazlakaEliteApp({super.key});

  @override
  State<FazlakaEliteApp> createState() => _FazlakaEliteAppState();
}

class _FazlakaEliteAppState extends State<FazlakaEliteApp> {
  ThemeMode? _manualMode;

  bool _isDaytimeNow() {
    final hour = DateTime.now().hour;
    return hour >= 6 && hour < 18;
  }

  ThemeMode get _effectiveThemeMode {
    if (_manualMode != null) return _manualMode!;
    return _isDaytimeNow() ? ThemeMode.light : ThemeMode.dark;
  }

  void _toggleThemeMode() {
    setState(() {
      final currentlyDark = _effectiveThemeMode == ThemeMode.dark;
      _manualMode = currentlyDark ? ThemeMode.light : ThemeMode.dark;
    });
  }

  @override
  Widget build(BuildContext context) {
    final lightTheme = ThemeData(
      useMaterial3: true,
      brightness: Brightness.light,
      scaffoldBackgroundColor: FazlakaColors.petrolLightSurface,
      colorScheme: const ColorScheme.light(
        primary: FazlakaColors.petrolMid,
        secondary: FazlakaColors.gold,
        surface: FazlakaColors.petrolLightCard,
      ),
      appBarTheme: const AppBarTheme(
        backgroundColor: FazlakaColors.petrolDark,
        foregroundColor: FazlakaColors.goldBright,
        centerTitle: true,
      ),
    );

    final darkTheme = ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      scaffoldBackgroundColor: FazlakaColors.petrolDark,
      colorScheme: const ColorScheme.dark(
        primary: FazlakaColors.gold,
        secondary: FazlakaColors.goldBright,
        surface: FazlakaColors.petrolMid,
      ),
      appBarTheme: const AppBarTheme(
        backgroundColor: FazlakaColors.petrolDark,
        foregroundColor: FazlakaColors.goldBright,
        centerTitle: true,
      ),
    );

    return MaterialApp(
      title: 'FAZLAKA ELITE',
      debugShowCheckedModeBanner: false,
      theme: lightTheme,
      darkTheme: darkTheme,
      themeMode: _effectiveThemeMode,
      builder: (context, child) {
        return Directionality(
          textDirection: TextDirection.rtl,
          child: child ?? const SizedBox.shrink(),
        );
      },
      home: FazlakaHomeShell(
        onToggleTheme: _toggleThemeMode,
        isDark: _effectiveThemeMode == ThemeMode.dark,
      ),
    );
  }
}

class FazlakaHomeShell extends StatefulWidget {
  const FazlakaHomeShell({
    super.key,
    required this.onToggleTheme,
    required this.isDark,
  });

  final VoidCallback onToggleTheme;
  final bool isDark;

  @override
  State<FazlakaHomeShell> createState() => _FazlakaHomeShellState();
}

class _FazlakaHomeShellState extends State<FazlakaHomeShell> {
  final LocalAuthentication _localAuth = LocalAuthentication();
  final PrintService _printService = PrintService();

  bool _isLocked = false;
  bool _hideSensitiveNumbers = false;
  int _selectedNavIndex = 0;
  double _drawerCash = 0;
  Map<String, double> _summary = {
    'liquid_and_stock': 0,
    'receivables': 0,
    'total_assets': 0,
    'net_profit': 0,
    'expenses': 0,
  };

  @override
  void initState() {
    super.initState();
    _refreshSummary();
  }

  Future<void> _refreshSummary() async {
    final data = await DbService.instance.getFinancialSummary(drawerCash: _drawerCash);
    if (!mounted) return;
    setState(() {
      _summary = data;
    });
  }

  Future<void> _authenticateWithBiometrics() async {
    try {
      final canCheck = await _localAuth.canCheckBiometrics;
      final isSupported = await _localAuth.isDeviceSupported();
      if (!canCheck && !isSupported) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('البصمة غير مفعلة أو غير مدعومة على هذا الجهاز')),
        );
        return;
      }

      final authenticated = await _localAuth.authenticate(
        localizedReason: 'تأكيد الهوية للوصول إلى FAZLAKA ELITE',
        options: const AuthenticationOptions(
          biometricOnly: false,
          stickyAuth: true,
        ),
      );

      if (authenticated && mounted) {
        setState(() {
          _isLocked = false;
        });
      }
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('تعذر التحقق بالبصمة حالياً')),
      );
    }
  }

  String _fmtMoney(double val) {
    if (_hideSensitiveNumbers) return '••••••';
    return '${val.toStringAsFixed(2)} ج.م';
  }

  Future<void> _quickGenerateWifiCard() async {
    final mikrotik = MikrotikService(
      host: '192.168.88.1',
      username: 'admin',
      password: '',
      defaultProfile: '2GB',
      defaultBytesLimit: 2000000000,
    );
    final code = mikrotik.generateSevenDigitCard();
    await DbService.instance.recordWifiCardSale(
      cardCode: code,
      price: 20,
      cost: 0,
      paidCash: 20,
    );
    final png = await _printService.buildWifiCardImage(
      cardCode: code,
      packageLabel: '2 جيجا',
      priceLabel: '20 ج.م',
      validityLabel: '3 أيام',
    );
    final escPos = _printService.encodeRasterEscPos(png);
    await _refreshSummary();

    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('تم توليد كارت $code (باقة 2 جيجا) وتجهيز ${escPos.length} بايت للطباعة 58mm'),
      ),
    );
  }

  Future<void> _showQuickExpenseDialog() async {
    final titleCtrl = TextEditingController();
    final amountCtrl = TextEditingController();

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('تسجيل مصروف'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: titleCtrl,
                decoration: const InputDecoration(labelText: 'بيان المصروف'),
              ),
              TextField(
                controller: amountCtrl,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(labelText: 'المبلغ (ج.م)'),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('إلغاء'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('حفظ'),
            ),
          ],
        ),
      ),
    );

    if (ok == true) {
      final amount = double.tryParse(amountCtrl.text.trim()) ?? 0;
      if (titleCtrl.text.trim().isNotEmpty && amount > 0) {
        await DbService.instance.addExpense(
          title: titleCtrl.text.trim(),
          amount: amount,
        );
        await _refreshSummary();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_isLocked) {
      return Scaffold(
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.fingerprint, size: 72, color: FazlakaColors.gold),
                const SizedBox(height: 16),
                const Text(
                  'FAZLAKA ELITE مقفل',
                  style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 20),
                FilledButton.icon(
                  onPressed: _authenticateWithBiometrics,
                  icon: const Icon(Icons.lock_open),
                  label: const Text('فتح بالبصمة'),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'FAZLAKA ELITE',
          style: TextStyle(fontWeight: FontWeight.w900, letterSpacing: 1.1),
        ),
        leading: IconButton(
          tooltip: 'قفل بالبصمة',
          icon: const Icon(Icons.fingerprint),
          onPressed: () => setState(() => _isLocked = true),
        ),
        actions: [
          IconButton(
            tooltip: _hideSensitiveNumbers ? 'إظهار الأرقام' : 'إخفاء الأرقام',
            icon: Icon(_hideSensitiveNumbers ? Icons.visibility : Icons.visibility_off),
            onPressed: () {
              setState(() => _hideSensitiveNumbers = !_hideSensitiveNumbers);
            },
          ),
          IconButton(
            tooltip: 'تبديل الوضع النهاري/الليلي',
            icon: Icon(widget.isDark ? Icons.wb_sunny : Icons.nightlight_round),
            onPressed: widget.onToggleTheme,
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _refreshSummary,
        child: ListView(
          padding: const EdgeInsets.all(14),
          children: [
            _buildAssetsCard(),
            const SizedBox(height: 12),
            _buildProfitRow(),
            const SizedBox(height: 16),
            const Text(
              'العمليات السريعة',
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 10),
            GridView.count(
              crossAxisCount: 2,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              mainAxisSpacing: 10,
              crossAxisSpacing: 10,
              childAspectRatio: 1.45,
              children: [
                _buildActionTile(
                  title: 'كارت WIFI (2 جيجا)',
                  subtitle: '7 أرقام بدون باسورد',
                  icon: Icons.wifi,
                  onTap: _quickGenerateWifiCard,
                ),
                _buildActionTile(
                  title: 'تسجيل مصروف',
                  subtitle: 'خصم من صافي الربح',
                  icon: Icons.receipt_long,
                  onTap: _showQuickExpenseDialog,
                ),
                _buildActionTile(
                  title: 'تحديث رصيد الدرج',
                  subtitle: 'سيولة نقدية حاضرة',
                  icon: Icons.account_balance_wallet,
                  onTap: () async {
                    setState(() => _drawerCash += 100);
                    await _refreshSummary();
                  },
                ),
                _buildActionTile(
                  title: 'إعادة حساب الأصول',
                  subtitle: 'مزامنة SQLite',
                  icon: Icons.sync,
                  onTap: _refreshSummary,
                ),
              ],
            ),
          ],
        ),
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _selectedNavIndex,
        onDestinationSelected: (idx) {
          setState(() => _selectedNavIndex = idx);
          _refreshSummary();
        },
        destinations: const [
          NavigationDestination(icon: Icon(Icons.home), label: 'الرئيسية'),
          NavigationDestination(icon: Icon(Icons.wifi), label: 'الكروت'),
          NavigationDestination(icon: Icon(Icons.point_of_sale), label: 'المبيعات'),
          NavigationDestination(icon: Icon(Icons.account_balance), label: 'الحساب'),
        ],
      ),
    );
  }

  Widget _buildAssetsCard() {
    return Card(
      color: FazlakaColors.petrolMid,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'إجمالي الأصول',
              style: TextStyle(color: FazlakaColors.goldBright, fontSize: 15),
            ),
            const SizedBox(height: 4),
            Text(
              _fmtMoney(_summary['total_assets'] ?? 0),
              style: const TextStyle(
                color: Colors.white,
                fontSize: 26,
                fontWeight: FontWeight.w900,
              ),
            ),
            const Divider(color: Colors.white24, height: 22),
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'سيولة وبضاعة حاضرة',
                        style: TextStyle(color: Colors.white70, fontSize: 12),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        _fmtMoney(_summary['liquid_and_stock'] ?? 0),
                        style: const TextStyle(
                          color: FazlakaColors.gold,
                          fontWeight: FontWeight.bold,
                          fontSize: 15,
                        ),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'ذمم وديون برّه',
                        style: TextStyle(color: Colors.white70, fontSize: 12),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        _fmtMoney(_summary['receivables'] ?? 0),
                        style: const TextStyle(
                          color: Colors.amberAccent,
                          fontWeight: FontWeight.bold,
                          fontSize: 15,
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
    );
  }

  Widget _buildProfitRow() {
    return Row(
      children: [
        Expanded(
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('صافي الربح', style: TextStyle(fontSize: 12)),
                  const SizedBox(height: 4),
                  Text(
                    _fmtMoney(_summary['net_profit'] ?? 0),
                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('إجمالي المصروفات', style: TextStyle(fontSize: 12)),
                  const SizedBox(height: 4),
                  Text(
                    _fmtMoney(_summary['expenses'] ?? 0),
                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildActionTile({
    required String title,
    required String subtitle,
    required IconData icon,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, color: FazlakaColors.gold, size: 28),
              const SizedBox(height: 8),
              Text(
                title,
                textAlign: TextAlign.center,
                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
              ),
              const SizedBox(height: 2),
              Text(
                subtitle,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 11, color: Colors.grey),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
