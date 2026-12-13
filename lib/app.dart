import 'package:flutter/material.dart';

import 'models/local_account.dart';
import 'models/meal_record.dart';
import 'screens/admin_workspace_screen.dart';
import 'screens/auth_flow_screen.dart';
import 'screens/user_workspace_screen.dart';
import 'services/nutrimate_api.dart';
import 'utils/app_colors.dart';
import 'widgets/brand_splash_screen.dart';

class NutriMateApp extends StatefulWidget {
  const NutriMateApp({super.key, this.api});

  final NutriMateApi? api;

  @override
  State<NutriMateApp> createState() => _NutriMateAppState();
}

class _NutriMateAppState extends State<NutriMateApp> {
  late final NutriMateApi _api;
  LocalAccount? _activeAccount;
  List<MealRecord> _meals = [];
  int _waterMl = 0;
  int _waterAdjustmentMl = 0;
  bool _ready = false;
  String? _startupError;

  @override
  void initState() {
    super.initState();
    _api = widget.api ?? NutriMateApi();
    _initialize();
  }

  Future<void> _initialize() async {
    try {
      await _api.initialize();
      final account = await _api.restoreSession();
      if (account != null) {
        _activeAccount = account;
        await _loadUserData(account);
      }
      if (mounted) setState(() => _ready = true);
    } on ApiException catch (error) {
      if (mounted) {
        setState(() {
          _startupError = error.message;
          _ready = true;
        });
      }
    }
  }

  Future<void> _loadUserData(LocalAccount account) async {
    if (account.isAdmin) {
      _meals = [];
      _waterMl = 0;
      return;
    }
    final (meals, water) = await (_api.meals(), _api.todayWaterDetails()).wait;
    _meals = meals;
    _waterMl = water['amount_ml'] as int? ?? 0;
    _waterAdjustmentMl = water['manual_adjustment_ml'] as int? ?? 0;
  }

  Future<void> _onAccountOpened(LocalAccount account) async {
    try {
      await _loadUserData(account);
    } on ApiException {
      rethrow;
    }
    if (!mounted) return;
    setState(() {
      _activeAccount = account;
    });
  }

  Future<void> _onLogout() async {
    await _api.logout();
    setState(() => _activeAccount = null);
  }

  void _onAccountUpdated(LocalAccount account) {
    if (mounted) setState(() => _activeAccount = account);
  }

  Future<void> _addMeal(MealRecord meal) async {
    final saved = await _api.createMeal(meal);
    if (mounted) setState(() => _meals.insert(0, saved));
  }

  Future<void> _removeMeal(MealRecord meal) async {
    await _api.deleteMeal(meal);
    if (mounted) {
      setState(() => _meals.removeWhere((item) => item.id == meal.id));
    }
  }

  Future<void> _updateMeal(String id, MealRecord meal) async {
    final updated = await _api.updateMeal(id, meal);
    if (mounted) {
      setState(() {
        final index = _meals.indexWhere((item) => item.id == id);
        if (index >= 0) _meals[index] = updated;
      });
    }
  }

  Future<void> _refreshUserData() async {
    final account = _activeAccount;
    if (account == null || account.isAdmin) return;
    final (meals, water) = await (_api.meals(), _api.todayWaterDetails()).wait;
    if (mounted) {
      setState(() {
        _meals = meals;
        _waterMl = water['amount_ml'] as int? ?? 0;
        _waterAdjustmentMl = water['manual_adjustment_ml'] as int? ?? 0;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final Widget home;
    if (!_ready) {
      home = const BrandSplashScreen(key: ValueKey('startup-loading'));
    } else if (_startupError != null) {
      home = BrandSplashScreen(
        key: const ValueKey('startup-error'),
        error: _startupError,
        onRetry: () => setState(() {
          _ready = false;
          _startupError = null;
          _initialize();
        }),
      );
    } else if (_activeAccount == null) {
      home = AuthFlowScreen(
        key: const ValueKey('authentication'),
        api: _api,
        onAccountOpened: _onAccountOpened,
      );
    } else if (_activeAccount!.isAdmin) {
      home = AdminWorkspaceScreen(
        key: const ValueKey('admin-workspace'),
        account: _activeAccount!,
        api: _api,
        onLogout: _onLogout,
      );
    } else {
      home = UserWorkspaceScreen(
        key: const ValueKey('user-workspace'),
        account: _activeAccount!,
        api: _api,
        meals: _meals,
        waterMl: _waterMl,
        waterAdjustmentMl: _waterAdjustmentMl,
        onAddMeal: _addMeal,
        onUpdateMeal: _updateMeal,
        onDeleteMeal: _removeMeal,
        onRefresh: _refreshUserData,
        onLogout: _onLogout,
        onAccountUpdated: _onAccountUpdated,
      );
    }

    return MaterialApp(
      title: 'NutriMate',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        scaffoldBackgroundColor: AppColors.background,
        colorScheme: ColorScheme.fromSeed(
          seedColor: AppColors.teal,
          primary: AppColors.teal,
          secondary: AppColors.blue,
          surface: Colors.white,
        ),
        appBarTheme: const AppBarTheme(
          backgroundColor: AppColors.background,
          foregroundColor: AppColors.navy,
          elevation: 0,
          centerTitle: false,
        ),
        inputDecorationTheme: InputDecorationTheme(
          filled: true,
          fillColor: const Color(0xFFF4F7F9),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: BorderSide.none,
          ),
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 14,
            vertical: 14,
          ),
        ),
      ),
      home: AnimatedSwitcher(
        duration: const Duration(milliseconds: 350),
        switchInCurve: Curves.easeOutCubic,
        switchOutCurve: Curves.easeInCubic,
        transitionBuilder: (child, animation) =>
            FadeTransition(opacity: animation, child: child),
        child: home,
      ),
    );
  }
}
