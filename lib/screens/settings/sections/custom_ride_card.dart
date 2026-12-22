import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../providers/mock_provider.dart';
import '../../../providers/stock_profile.dart';
import '../../../services/analytics_logger.dart';
import '../../../state/format_settings.dart';
import '../../../state/scooter_capabilities.dart';
import '../../../state/toast_state.dart';
import '../../../models/vehicle_data.dart';
import '../../../theme/colors.dart';
import '../../../theme/tokens.dart';
import '../../../theme/typography.dart';
import '../widgets.dart';

/// The rider's own ride mode (MoveOS 5): on or off the handlebar switch,
/// whether the scooter starts in it, and its power, top speed, throttle and
/// regen, held to what the scooter's own dashboard allows for this model.
/// Nothing shows on a scooter that never reports the mode. Renamed with
/// OpenDash's own keys where the scooter's software takes a name.
class CustomRideCard extends ConsumerStatefulWidget {
  const CustomRideCard({super.key});

  static const throttleLabels = {0: 'Low', 1: 'Medium', 2: 'High'};
  static const regenLabels = {0: 'Off', 1: 'Highway (light)', 2: 'Default', 3: 'City (strong)'};

  @override
  ConsumerState<CustomRideCard> createState() => _CustomRideCardState();
}

class _CustomRideCardState extends ConsumerState<CustomRideCard> {
  // What the rider has moved and not saved; null follows the scooter.
  int? _power, _topSpeed, _throttle, _regen;
  var _busy = false;

  /// The name being typed; null while the rename keys are closed.
  String? _naming;

  void _forget() => _power = _topSpeed = _throttle = _regen = null;

  Future<void> _switch(String what, Future<bool> Function() send) async {
    if (_busy) return;
    setState(() => _busy = true);
    uiTap('custom-ride-$what');
    await send();
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _save(VehicleNotifier n, {required int power, required int topSpeed, required int throttle, required int regen}) async {
    if (_busy) return;
    setState(() => _busy = true);
    uiTap('custom-ride-save');
    final ok = await n.saveCustomRide(topSpeedKmh: topSpeed, powerPercent: power, throttle: throttle, regen: regen);
    if (!mounted) return;
    final toast = ref.read(toastProvider.notifier);
    switch (ok) {
      case true:
        _forget();
        toast.show('Ride mode saved', type: ToastType.success);
      case false:
        toast.show('The scooter did not take the changes', type: ToastType.warning);
      case null:
        toast.show('No answer. Check the values after unlocking', type: ToastType.warning);
    }
    setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final c = ref.watch(vehicleProvider.select((v) => v.customRide));
    final active = ref.watch(vehicleProvider.select((v) => v.customRideActive));
    // The limits follow the scooter's model, which arrives after the mode.
    ref.watch(vehicleProvider.select((v) => v.vehicleType));
    final useMiles = ref.watch(useMilesProvider);
    // 5.0.x hides the custom mode when the tech pack has DIY_MODE off.
    if (!c.known || !ref.watch(scooterCapabilitiesProvider.select((s) => s.diyMode))) return const SizedBox.shrink();
    final n = ref.read(vehicleProvider.notifier);
    final limits = n.customRideLimits;
    String speed(int kmh) => '${toDisplayDistance(kmh, useMiles)} ${speedUnit(useMiles)}';
    String km(int? v) => v == null ? '—' : '${toDisplayDistance(v, useMiles)} ${distanceUnit(useMiles)}';

    final sPower = c.powerPercent, sSpeed = c.topSpeedKmh, sThrottle = c.throttle, sRegen = c.regen;
    final editable = limits != null && sPower != null && sSpeed != null && sThrottle != null && sRegen != null && c.enabled != null;

    return Column(
      key: const ValueKey('custom-ride-card'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(child: SectionHeader('DIY mode · ${c.label}')),
            if (n.renamesCustomRide && _naming == null)
              TextButtonLink(
                'Rename',
                key: const ValueKey('custom-ride-rename'),
                onTap: () {
                  if (_busy) return;
                  uiTap('custom-ride-rename');
                  setState(() => _naming = c.label.toUpperCase());
                },
              ),
          ],
        ),
        if (_naming != null) ..._renamer(n),
        ToggleRow(
          key: const ValueKey('custom-ride-enabled'),
          label: 'DIY mode',
          caption: active ? 'In use now' : 'Your own mode on the handlebar switch',
          value: c.enabled == true,
          enabled: !_busy && c.enabled != null,
          onChanged: (on) => _switch('enabled', () => n.setCustomRideEnabled(on)),
        ),
        if (n.customRideSendsDefault)
          ToggleRow(
            key: const ValueKey('custom-ride-default'),
            label: 'Start in this mode',
            caption: 'Every ride begins in your mode',
            value: c.isDefault == true,
            enabled: !_busy && c.enabled == true,
            onChanged: (on) => _switch('default', () => n.setCustomRideDefault(on)),
          ),
        if (!editable) ...[
          KeyValueRow('Top speed', sSpeed == null ? '—' : speed(sSpeed)),
          KeyValueRow('Power', sPower == null ? '—' : '$sPower %'),
          KeyValueRow('Throttle response', CustomRideCard.throttleLabels[sThrottle] ?? '—'),
          KeyValueRow('Regen', CustomRideCard.regenLabels[sRegen] ?? '—'),
          KeyValueRow('Range', km(c.rangeKm)),
          Padding(
            padding: const EdgeInsets.only(top: 4, bottom: 8),
            child: Text('Its values are set on the stock dashboard for this scooter.', style: DashText.caption(DashType.floor)),
          ),
        ] else
          ..._editor(n, limits, speed, km(c.rangeKm), power: sPower, topSpeed: sSpeed, throttle: sThrottle, regen: sRegen),
        const SettingsDivider(),
      ],
    );
  }

  static const _keyRows = ['1234567890', 'QWERTYUIOP', 'ASDFGHJKL', 'ZXCVBNM'];
  static const _keyGap = 4.0;

  Future<void> _rename(VehicleNotifier n, String name) async {
    if (_busy) return;
    setState(() => _busy = true);
    uiTap('custom-ride-rename-save');
    final ok = await n.renameCustomRide(name);
    if (!mounted) return;
    if (ok) {
      ref.read(toastProvider.notifier).show('Renamed to ${name.trim()}', type: ToastType.success);
      _naming = null;
    }
    setState(() => _busy = false);
  }

  List<Widget> _renamer(VehicleNotifier n) {
    final name = _naming!;
    final problem = CustomRideMode.nameProblem(name);
    void type(String key) {
      if (_busy) return;
      // Two keys inside one frame: each builds on the last, not on the frame's.
      setState(() {
        final now = _naming ?? '';
        if (key == '⌫') {
          if (now.isNotEmpty) _naming = now.substring(0, now.length - 1);
        } else if (now.length < CustomRideMode.maxNameLength) {
          _naming = now + key;
        }
      });
    }

    Widget key(String label, {double flex = 1, String? id}) => Expanded(
          flex: (flex * 10).round(),
          child: GestureDetector(
            key: ValueKey('rename-key-${id ?? label}'),
            behavior: HitTestBehavior.opaque,
            onTap: () => type(label == 'SPACE' ? ' ' : label),
            child: Container(
              height: DashTouch.control,
              alignment: Alignment.center,
              decoration: BoxDecoration(color: DashColors.inkLift, borderRadius: BorderRadius.circular(DashRadius.card)),
              child: Text(label, style: DashText.value(label.length > 1 && label != '⌫' ? 20 : 24)),
            ),
          ),
        );

    Widget row(List<Widget> keys) => Padding(
          padding: const EdgeInsets.only(bottom: _keyGap),
          child: Row(
            children: [
              for (final (i, k) in keys.indexed) ...[if (i > 0) const SizedBox(width: _keyGap), k],
            ],
          ),
        );

    return [
      Container(
        key: const ValueKey('custom-ride-name'),
        height: DashTouch.control,
        alignment: Alignment.centerLeft,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        decoration: BoxDecoration(border: Border.all(color: DashColors.ash), borderRadius: BorderRadius.circular(DashRadius.card)),
        child: Text(name.isEmpty ? ' ' : name, style: DashText.value(28)),
      ),
      Padding(
        padding: const EdgeInsets.only(top: 6, bottom: 10),
        child: Text(
          problem ?? 'Up to ${CustomRideMode.maxNameLength} characters, shown on the dial while you ride in it',
          key: const ValueKey('custom-ride-name-note'),
          style: DashText.caption(DashType.floor, color: problem == null ? DashColors.ash : DashColors.warning),
        ),
      ),
      for (final (i, letters) in _keyRows.indexed)
        row([
          for (final ch in letters.split('')) key(ch),
          if (i == 2) key('⌫', id: 'delete'),
          if (i == 3) key('SPACE', flex: 3, id: 'space'),
        ]),
      Padding(
        padding: const EdgeInsets.only(top: 8, bottom: 8),
        child: Row(
          children: [
            PrimaryButton(
              _busy ? 'Saving…' : 'Save name',
              key: const ValueKey('custom-ride-rename-save'),
              onTap: () {
                if (problem != null || _busy) return;
                _rename(n, name);
              },
            ),
            const SizedBox(width: 20),
            TextButtonLink(
              'Cancel',
              key: const ValueKey('custom-ride-rename-cancel'),
              onTap: () {
                if (!_busy) setState(() => _naming = null);
              },
            ),
          ],
        ),
      ),
      const SizedBox(height: 8),
    ];
  }

  List<Widget> _editor(
    VehicleNotifier n,
    CustomRideLimits limits,
    String Function(int) speed,
    String range, {
    required int power,
    required int topSpeed,
    required int throttle,
    required int regen,
  }) {
    final dPower = _power ?? power;
    final cap = limits.maxTopSpeed(dPower);
    // Shown at once, sent only with Save. A mode the scooter reports
    // outside this table (saved on other software) is shown as it is until
    // the rider moves something.
    final touched = _power != null || _topSpeed != null;
    final dSpeed = touched ? (_topSpeed ?? topSpeed).clamp(CustomRideLimits.minTopSpeed, cap) : topSpeed;
    final dThrottle = _throttle ?? throttle;
    final dRegen = _regen ?? regen;
    final changed = dPower != power || dSpeed != topSpeed || dThrottle != throttle || dRegen != regen;
    final valid = limits.allows(power: dPower, topSpeed: dSpeed) &&
        CustomRideLimits.throttles.contains(dThrottle) &&
        CustomRideLimits.regens.contains(dRegen);
    Widget chips(String label, String id, Map<int, String> labels, int value, ValueChanged<int> pick) => Padding(
          padding: const EdgeInsets.only(top: 12, bottom: 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: DashText.caption(20)),
              const SizedBox(height: 8),
              ChipRow<int>(
                key: ValueKey('custom-ride-$id'),
                options: labels.keys.toList(),
                // A level the scooter reports and nothing defines selects no chip.
                value: value,
                label: (i) => labels[i]!,
                onSelected: _busy ? (_) {} : pick,
              ),
            ],
          ),
        );
    return [
      SliderRow(
        key: const ValueKey('custom-ride-power'),
        label: 'Max power',
        value: dPower.toDouble(),
        min: CustomRideLimits.powers.first.toDouble(),
        max: CustomRideLimits.powers.last.toDouble(),
        step: 10,
        divisions: CustomRideLimits.powers.length - 1,
        display: '$dPower %',
        onChanged: _busy ? null : (v) => setState(() => _power = (v / 10).round() * 10),
        // Stock lowers the stored top speed when a power change ends below
        // it, and raising power again leaves it where it is.
        onChangeEnd: _busy
            ? null
            : (v) => setState(() {
                  _power = (v / 10).round() * 10;
                  _topSpeed = (_topSpeed ?? topSpeed).clamp(CustomRideLimits.minTopSpeed, limits.maxTopSpeed(_power!));
                }),
      ),
      // As on the stock dashboard: one scale per model that does not move
      // with power, so the two sliders read independently; the cap at this
      // power is where the thumb stops.
      SliderRow(
        key: const ValueKey('custom-ride-speed'),
        label: 'Top speed',
        value: dSpeed.toDouble(),
        min: CustomRideLimits.minTopSpeed.toDouble(),
        max: limits.highestTopSpeed.toDouble(),
        limit: cap.toDouble(),
        step: CustomRideLimits.speedStep.toDouble(),
        divisions: (limits.highestTopSpeed - CustomRideLimits.minTopSpeed) ~/ CustomRideLimits.speedStep,
        display: speed(dSpeed),
        onChanged: _busy
            ? null
            : (v) => setState(() => _topSpeed = (v / CustomRideLimits.speedStep).round() * CustomRideLimits.speedStep),
      ),
      if (cap < limits.highestTopSpeed)
        Padding(
          key: const ValueKey('custom-ride-speed-cap'),
          padding: const EdgeInsets.only(bottom: 4),
          child: Text('Up to ${speed(cap)} at $dPower % power', style: DashText.caption(DashType.floor)),
        ),
      chips('Throttle response', 'throttle', CustomRideCard.throttleLabels, dThrottle, (i) => setState(() => _throttle = i)),
      chips('Regen', 'regen', CustomRideCard.regenLabels, dRegen, (i) => setState(() => _regen = i)),
      KeyValueRow('Range', range),
      if (changed)
        Padding(
          padding: const EdgeInsets.only(top: 8, bottom: 8),
          child: Row(
            children: [
              PrimaryButton(
                _busy ? 'Saving…' : 'Save',
                key: const ValueKey('custom-ride-save'),
                onTap: () {
                  if (!valid || _busy) return;
                  _save(n, power: dPower, topSpeed: dSpeed, throttle: dThrottle, regen: dRegen);
                },
              ),
              const SizedBox(width: 20),
              TextButtonLink(
                'Cancel',
                key: const ValueKey('custom-ride-cancel'),
                onTap: () {
                  if (!_busy) setState(_forget);
                },
              ),
            ],
          ),
        ),
    ];
  }
}
