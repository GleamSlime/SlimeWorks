import 'package:slime_works/mock/data/mijia_mock_data.dart';
import 'package:slime_works/mock/mock_mode.dart';
import 'package:slime_works/src/rust/api/mijia.dart' as rust;

MockMijiaData get _m => MockMijiaData.instance;

String mijiaInit({required String configJson}) {
  if (MockMode.enabled) return configJson;
  return rust.mijiaInit(configJson: configJson);
}

Future<String> mijiaLogin({required String username, required String password}) async {
  if (MockMode.enabled) return _m.getStatusJson();
  return rust.mijiaLogin(username: username, password: password);
}

Future<String> mijiaQrStart() async {
  if (MockMode.enabled) return _m.getQrStartJson();
  return rust.mijiaQrStart();
}

String mijiaQrStatus() {
  if (MockMode.enabled) return _m.getQrStatusJson();
  return rust.mijiaQrStatus();
}

void mijiaQrCancel() {
  if (MockMode.enabled) return;
  rust.mijiaQrCancel();
}

void mijiaLogout() {
  if (MockMode.enabled) return;
  rust.mijiaLogout();
}

Future<String> mijiaRefreshDevices() async {
  if (MockMode.enabled) return _m.getDevicesJson();
  return rust.mijiaRefreshDevices();
}

String mijiaGetOverviews() {
  if (MockMode.enabled) return _m.getOverviewsJson();
  return rust.mijiaGetOverviews();
}

Future<String> mijiaFetchOnce() async {
  if (MockMode.enabled) return '抓取成功：2/2（演示）';
  return rust.mijiaFetchOnce();
}

Future<void> mijiaStartPolling() async {
  if (MockMode.enabled) return;
  await rust.mijiaStartPolling();
}

Future<void> mijiaStopPolling() async {
  if (MockMode.enabled) return;
  await rust.mijiaStopPolling();
}

Future<void> mijiaSetSwitch({required String did, required bool on}) async {
  if (MockMode.enabled) return;
  await rust.mijiaSetSwitch(did: did, on_: on);
}

String mijiaGetTrend({required String did, required String range}) {
  if (MockMode.enabled) return _m.getTrendJson(did, range);
  return rust.mijiaGetTrend(did: did, range: range);
}

String mijiaGetEnergyStats({
  required String did,
  required String preset,
  required String anchor,
}) {
  if (MockMode.enabled) return _m.getEnergyStatsJson(did, preset, anchor);
  return rust.mijiaGetEnergyStats(did: did, preset: preset, anchor: anchor);
}

String mijiaGetSummary({required String did}) {
  if (MockMode.enabled) return _m.getSummaryJson(did);
  return rust.mijiaGetSummary(did: did);
}

void mijiaUpdateConfig({required String configJson}) {
  if (MockMode.enabled) return;
  rust.mijiaUpdateConfig(configJson: configJson);
}

String mijiaGetConfig() {
  if (MockMode.enabled) return '{}';
  return rust.mijiaGetConfig();
}

void mijiaSetEnabled({required bool enabled}) {
  if (MockMode.enabled) return;
  rust.mijiaSetEnabled(enabled: enabled);
}

String mijiaGetStatus() {
  if (MockMode.enabled) return _m.getStatusJson();
  return rust.mijiaGetStatus();
}

String mijiaGetLogs() {
  if (MockMode.enabled) return _m.getLogsJson();
  return rust.mijiaGetLogs();
}

void mijiaClearLogs() {
  if (MockMode.enabled) return;
  rust.mijiaClearLogs();
}
