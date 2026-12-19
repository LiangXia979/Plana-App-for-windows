import 'package:plana_app/core/store/app_stores.dart';
import 'package:plana_app/core/ui/ai_automation_notice.dart';

/// Test fixture for returning users who have already seen the current notice.
Future<AppStores> storesWithAutomationNotice() async {
  final stores = AppStores.ephemeral();
  await stores.prefs.write(
    key: automationNoticeKey,
    value: automationNoticeVersion,
  );
  return stores;
}
