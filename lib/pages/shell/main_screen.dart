import 'package:material_ui/material_ui.dart';

import '../../core/constants/app_colors.dart';
import '../../core/constants/app_constants.dart';
import '../../core/constants/app_strings.dart';
import '../../core/constants/ui_constants.dart';
import '../../data/repositories/docket_repository.dart';
import '../../data/repositories/settings_repository.dart';
import '../analytics/analytics_page.dart';
import '../analytics/services/docket_source_provider.dart';
import '../home/home_page.dart';
import '../plans/plans_page.dart';
import '../settings/settings_page.dart';

/// The bottom bar's tabs, in the bar's and the page stack's order.
enum _Tab { home, plans, analytics, settings }

class MainScreen extends StatefulWidget {
  const MainScreen({
    required this.repository,
    required this.sourceProvider,
    required this.settingsRepository,
    required this.openDayRequest,
    super.key,
  });

  final DocketRepository repository;
  final DocketSourceProvider sourceProvider;
  final SettingsRepository settingsRepository;

  /// Set (by the notification tap handler) to the day whose popup
  /// should open; MainScreen switches to the Home tab and HomePage
  /// consumes the request.
  final ValueNotifier<DateTime?> openDayRequest;

  @override
  State<MainScreen> createState() => _MainScreenState();
}

class _MainScreenState extends State<MainScreen> {
  int _selectedIndex = _Tab.home.index;
  final _activeTabNotifier = ValueNotifier<int>(_Tab.home.index);

  // Cheap tabs: constructed eagerly so switching between them is
  // instant and their state persists while the planner is open.
  late final HomePage _homePage;
  late final PlansPage _plansPage;
  late final SettingsPage _settingsPage;

  // Analytics: constructed on first tab-tap, then persisted. Nothing
  // analytics-related (controller, listeners, queries, cache) exists
  // in the widget tree until the user asks for it. This is what keeps
  // analytics from impacting home-first-open or other tabs — it simply
  // isn't running until visited.
  AnalyticsPage? _analyticsPage;

  final SettingsPageController _settingsController = SettingsPageController();

  @override
  void initState() {
    super.initState();
    _homePage = HomePage(
      repository: widget.repository,
      activeTabNotifier: _activeTabNotifier,
      tabIndex: _Tab.home.index,
      openDayRequest: widget.openDayRequest,
    );
    _plansPage = PlansPage(
      repository: widget.repository,
      activeTabNotifier: _activeTabNotifier,
      tabIndex: _Tab.plans.index,
    );
    _settingsPage = SettingsPage(
      repository: widget.repository,
      controller: _settingsController,
    );

    widget.openDayRequest.addListener(_onOpenDayRequest);
    // A request set before this listener existed (a cold-start
    // notification tap) fires no notification — check the current
    // value once after the first frame.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _onOpenDayRequest();
    });
  }

  /// Switches to the Home tab when a day-popup request arrives so
  /// HomePage can open the requested day from its calendar cell.
  void _onOpenDayRequest() {
    if (widget.openDayRequest.value == null) return;
    _onItemTapped(_Tab.home.index);
  }

  /// Lazy-builds the analytics page on first visit. Idempotent — safe
  /// to call on every tap; only the first call does real work. Once
  /// built, the page remains in the children list while the planner is
  /// open, so its cache, scroll position, and controller-level
  /// subscriptions survive tab switches.
  void _ensureAnalyticsBuilt() {
    _analyticsPage ??= AnalyticsPage(
      repository: widget.repository,
      sourceProvider: widget.sourceProvider,
      settingsRepository: widget.settingsRepository,
      activeTabNotifier: _activeTabNotifier,
      tabIndex: _Tab.analytics.index,
    );
  }

  @override
  void dispose() {
    widget.openDayRequest.removeListener(_onOpenDayRequest);
    _activeTabNotifier.dispose();
    super.dispose();
  }

  Future<void> _onItemTapped(int index) async {
    // If leaving Settings, commit any unsaved changes.
    if (_selectedIndex == _Tab.settings.index && index != _Tab.settings.index) {
      await _settingsController.commit?.call();
    }

    // Build analytics the first time the user asks for it.
    if (index == _Tab.analytics.index) _ensureAnalyticsBuilt();

    // Each tab's controller reads the notifier as events arrive to tell
    // whether its tab is shown, the Analytics one from its first visit.
    _activeTabNotifier.value = index;
    setState(() => _selectedIndex = index);
  }

  Widget _navIcon(IconData icon, _Tab tab) {
    return Icon(
      icon,
      size: AppConstants.navIconHeight,
      color: _selectedIndex == tab.index
          ? AppColors.navigationIconSelected
          : AppColors.navigationIconDefault,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.backgroundPrimary,
      body: IndexedStack(
        index: _selectedIndex,
        children: [
          _homePage,
          _plansPage,
          // Placeholder until the user first visits analytics. Once
          // _analyticsPage is constructed it stays non-null forever,
          // so this conditional only swings one direction.
          _analyticsPage ?? const SizedBox.shrink(),
          _settingsPage,
        ],
      ),
      bottomNavigationBar: Container(
        decoration: const BoxDecoration(
          color: AppColors.backgroundPrimary,
          border: Border(
            top: BorderSide(
              color: AppColors.borderSubtle,
              width: UIConstants.strokeThin,
            ),
          ),
        ),
        child: NavigationBar(
          backgroundColor: Colors.transparent,
          indicatorColor: Colors.transparent,
          selectedIndex: _selectedIndex,
          onDestinationSelected: _onItemTapped,
          labelBehavior: NavigationDestinationLabelBehavior.alwaysHide,
          height: AppConstants.navBarHeight,
          destinations: [
            NavigationDestination(
              icon: _navIcon(Icons.calendar_month_outlined, _Tab.home),
              label: 'Home',
            ),
            NavigationDestination(
              icon: _navIcon(Icons.checklist_outlined, _Tab.plans),
              label: AppStrings.tasks,
            ),
            NavigationDestination(
              icon: _navIcon(Icons.bar_chart_outlined, _Tab.analytics),
              label: AppStrings.analytics,
            ),
            NavigationDestination(
              icon: _navIcon(Icons.settings_outlined, _Tab.settings),
              label: AppStrings.settings,
            ),
          ],
        ),
      ),
    );
  }
}
