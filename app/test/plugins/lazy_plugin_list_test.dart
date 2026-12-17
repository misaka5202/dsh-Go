import 'package:dsh_app/state/plugins_state.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_plugin_host.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('the bundle list is read only after a plugin UI activates it', () async {
    final carrier = FakePluginCarrier();
    final client = DshClient.withCarrier(carrier);
    await client.mux.ready();
    addTearDown(client.close);
    var reads = 0;
    carrier.handlers['pluginManager/listBundles'] = (_) {
      reads++;
      return sampleBundles;
    };
    final container = ProviderContainer(
      overrides: pluginOverrides(fakeHost(client), activatePluginList: false),
    );
    addTearDown(container.dispose);

    final sub = container.listen(installedPluginsProvider, (_, _) {});
    addTearDown(sub.close);
    await pumpEventQueue();
    expect(reads, 0, reason: 'no plugin UI opened: the list stays unread');
    expect(container.read(installedPluginsProvider).value, isNull);

    container.read(pluginListActiveProvider.notifier).activate();
    await pumpEventQueue();
    expect(reads, 1);
    expect(container.read(installedPluginsProvider).value?.isNotEmpty, isTrue);
  });
}
