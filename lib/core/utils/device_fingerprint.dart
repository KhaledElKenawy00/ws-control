import 'dart:io';
import 'package:device_info_plus/device_info_plus.dart';

class DeviceFingerprint {
  static Future<String> generate() async {
    final info = DeviceInfoPlugin();
    if (Platform.isWindows) {
      final w = await info.windowsInfo;
      return 'win|${w.computerName}|${w.numberOfCores}|${w.systemMemoryInMegabytes}';
    }
    if (Platform.isLinux) {
      final l = await info.linuxInfo;
      return 'linux|${l.name}|${l.version}|${l.id}';
    }
    if (Platform.isMacOS) {
      final m = await info.macOsInfo;
      return 'mac|${m.computerName}|${m.hostName}';
    }
    return 'unknown|${DateTime.now().millisecondsSinceEpoch}';
  }
}
