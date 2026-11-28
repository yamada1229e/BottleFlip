import '../domain/models.dart';
import 'pwa_info.dart';

PwaInfo pwaInfo() => const PwaInfo();
Stream<void> pwaChanges() => const Stream.empty();
Future<bool> installApp() async => false;
Future<void> checkForUpdate() async {}
void setAppBadge(int count) {}
void enableSound(bool value) {}
void playSound(AppSound sound) {}

Future<void> prepareOffline() async {}
