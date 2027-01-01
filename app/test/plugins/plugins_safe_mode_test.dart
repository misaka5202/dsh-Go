import 'package:dsh_app/state/plugins_state.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_plugin_host.dart';

void main() {
  late FakePluginCarrier carrier;
  late DshClient client;

  setUp(() {
    carrier = FakePluginCarrier();
    client = DshClient.withCarrier(carrier);
    carrier.handlers['pluginManager/listBundles'] = (_) => sampleBundles;
  });

  tearDown(() => client.close());

  test('a local engine in safe mode never installs', () {
    final host = PluginHost.of(fakeHost(client), safeMode: true);
    expect(host.canInstall, isFalse);
    expect(PluginHost.of(fakeHost(client)).canInstall, isTrue);
  });
}
