import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash/models/vehicle_data.dart';
import 'package:opendash/providers/mock_provider.dart';
import 'package:opendash/state/switch_test.dart';

class _Vehicle extends VehicleNotifier {
  void put(VehicleData Function(VehicleData v) f) => state = f(state);
}

void main() {
  test('no frames from the handlebar: every switch has no signal, none has worked', () {
    for (final k in SwitchKind.values) {
      expect(switchState(k, null, {k}), SwitchState.noSignal, reason: k.name);
    }
  });

  test('held is pressed; let go after it was seen is worked; never seen is untried', () {
    const held = LiveInputs(horn: true);
    expect(switchState(SwitchKind.horn, held, {}), SwitchState.pressed);
    expect(switchState(SwitchKind.horn, const LiveInputs(), {SwitchKind.horn}), SwitchState.worked);
    expect(switchState(SwitchKind.frontBrake, const LiveInputs(), {}), SwitchState.untried);
  });

  test('every switch reads its own input', () {
    final on = {
      SwitchKind.horn: const LiveInputs(horn: true),
      SwitchKind.frontBrake: const LiveInputs(frontBrake: true),
      SwitchKind.rearBrake: const LiveInputs(rearBrake: true),
      SwitchKind.leftIndicator: const LiveInputs(leftIndicator: true),
      SwitchKind.rightIndicator: const LiveInputs(rightIndicator: true),
      SwitchKind.beam: const LiveInputs(beam: true),
      SwitchKind.driveModeBtn: const LiveInputs(driveModeBtn: true),
      SwitchKind.cruise: const LiveInputs(cruise: true),
    };
    for (final MapEntry(key: k, value: inputs) in on.entries) {
      for (final other in SwitchKind.values) {
        expect(switchState(other, inputs, {}), other == k ? SwitchState.pressed : SwitchState.untried, reason: '${k.name} → ${other.name}');
      }
    }
  });

  test('the notifier remembers what was pressed until reset', () {
    final c = ProviderContainer(overrides: [vehicleProvider.overrideWith(_Vehicle.new)]);
    addTearDown(c.dispose);
    c.listen(switchTestProvider, (_, _) {});
    final v = c.read(vehicleProvider.notifier) as _Vehicle;
    v.put((d) => d.copyWith(liveInputs: const LiveInputs(horn: true)));
    v.put((d) => d.copyWith(liveInputs: const LiveInputs()));
    expect(c.read(switchTestProvider), {SwitchKind.horn});
    c.read(switchTestProvider.notifier).reset();
    expect(c.read(switchTestProvider), isEmpty);
  });

  test('a switch held as the test starts is ticked once it is let go', () {
    final c = ProviderContainer(overrides: [vehicleProvider.overrideWith(_Vehicle.new)]);
    addTearDown(c.dispose);
    c.listen(switchTestProvider, (_, _) {});
    c.read(switchTestProvider.notifier).reset(current: const LiveInputs(horn: true));
    expect(c.read(switchTestProvider), {SwitchKind.horn});
    expect(switchState(SwitchKind.horn, const LiveInputs(), c.read(switchTestProvider)), SwitchState.worked);
  });
}
