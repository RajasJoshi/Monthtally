import 'package:material_ui/material_ui.dart';

import '../app_controller.dart';
import '../upload/uploader.dart';
import 'analytics_page.dart';
import 'clients_page.dart';
import 'invoices_page.dart';
import 'settings_page.dart';
import 'timesheet_page.dart';

class MonthtallyApp extends StatelessWidget {
  const MonthtallyApp({super.key, required this.controller});
  final AppController controller;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Monthtally',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(colorSchemeSeed: const Color(0xFF1F4E79)),
      darkTheme: ThemeData(
          colorSchemeSeed: const Color(0xFF1F4E79), brightness: Brightness.dark),
      home: HomePage(controller: controller),
    );
  }
}

class HomePage extends StatefulWidget {
  const HomePage({super.key, required this.controller});
  final AppController controller;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  int index = 0;
  bool toolBannerClosed = false;
  bool _toolCheckStarted = false;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final c = widget.controller;
        if (!c.loaded) {
          return const Scaffold(body: Center(child: CircularProgressIndicator()));
        }
        if (!_toolCheckStarted) {
          _toolCheckStarted = true;
          // Making invoices works without it, so this never blocks the app.
          c.checkUploadTool();
        }
        final tool = c.toolStatus;
        final showToolBanner = !toolBannerClosed &&
            tool != null &&
            (tool.state == DriveState.toolMissing || tool.state == DriveState.toolTooOld);
        final pages = [
          TimesheetPage(controller: c, onAddClient: () => setState(() => index = 3)),
          InvoicesPage(controller: c),
          AnalyticsPage(controller: c),
          ClientsPage(controller: c),
          SettingsPage(controller: c),
        ];
        return Scaffold(
          body: Column(children: [
            if (c.loadError != null)
              MaterialBanner(
                content: Text('Could not open your data file, so nothing was loaded and '
                    'nothing will be saved over it until you restart: ${c.loadError}'),
                actions: const [SizedBox.shrink()],
              ),
            if (c.startupNotice != null)
              MaterialBanner(
                leading: const Icon(Icons.info_outline),
                content: Text(c.startupNotice!),
                actions: [
                  TextButton(
                      onPressed: () => setState(() => c.startupNotice = null),
                      child: const Text('OK')),
                ],
              ),
            if (showToolBanner)
              MaterialBanner(
                leading: const Icon(Icons.cloud_off_outlined),
                content: Text('Uploading to Proton Drive won\'t work yet: ${tool.message}'),
                actions: [
                  TextButton(
                      onPressed: () => setState(() => index = 4),
                      child: const Text('Open Settings')),
                  TextButton(
                      onPressed: () => setState(() => toolBannerClosed = true),
                      child: const Text('Dismiss')),
                ],
              ),
            Expanded(
              child: Row(children: [
                NavigationRail(
                  selectedIndex: index,
                  labelType: NavigationRailLabelType.all,
                  onDestinationSelected: (i) => setState(() => index = i),
                  destinations: const [
                    NavigationRailDestination(
                        icon: Icon(Icons.schedule), label: Text('Timesheet')),
                    NavigationRailDestination(
                        icon: Icon(Icons.receipt_long_outlined), label: Text('Invoices')),
                    NavigationRailDestination(
                        icon: Icon(Icons.insights_outlined), label: Text('Analytics')),
                    NavigationRailDestination(
                        icon: Icon(Icons.people_outline), label: Text('Clients')),
                    NavigationRailDestination(
                        icon: Icon(Icons.settings_outlined), label: Text('Settings')),
                  ],
                ),
                const VerticalDivider(width: 1),
                Expanded(child: pages[index]),
              ]),
            ),
          ]),
        );
      },
    );
  }
}
