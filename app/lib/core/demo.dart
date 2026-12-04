/// A made-up server, "Tower", that fills every screen without a network: for
/// people without an Unraid server at hand, and for the store's screenshots
/// (tool/store_assets_test.dart draws them from the same figures).
///
/// Nothing here opens a connection or touches secure storage. Its figures move
/// a little with each reading, and its operator actions change only what is
/// kept in memory here.
library;

import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'agent_client.dart';
import 'containers.dart';
import 'dashboard.dart';
import 'docker.dart';
import 'monitoring.dart';
import 'overview.dart';
import 'preferences.dart';
import 'server_info.dart';
import 'server_profile.dart';
import 'vms.dart';

/// Never a device id an agent hands out: those are UUIDs.
const demoServerId = 'demo-tower';

bool isDemo(String id) => id == demoServerId;

/// Kept only in memory: it is never added to the paired servers.
final demoServer = ServerProfile(
  id: demoServerId,
  name: 'Tower',
  url: Uri.parse('https://tower.local:8750'),
  fingerprint: '0' * 64,
  role: Role.operator,
  token: '',
);

const _gib = 1024 * 1024 * 1024;
const _tb = 1000 * 1000 * 1000 * 1000;

Capabilities _capabilities(List<String> features) => Capabilities.fromJson({
  'agentVersion': '0.11.0',
  'features': [
    for (final id in features) {'id': id, 'available': true},
  ],
});

/// What the agent's `/v1/system` would say.
Json demoSystemJson({double cpu = 23, double rx = 4.2e6, double tx = 0.9e6}) => {
  'uptimeSeconds': 1123200,
  'cpu': {
    'cores': 16,
    'usagePercent': cpu,
    'threads': [
      for (var thread = 0; thread < 16; thread++) (cpu + 40 * math.sin(thread * 1.7)).clamp(2, 97),
    ],
    'mhz': 4650,
  },
  'memory': {
    'totalBytes': 64 * _gib,
    'availableBytes': 34 * _gib,
    'usedBytes': 30 * _gib,
    'freeBytes': 9 * _gib,
    'cacheBytes': 25 * _gib,
    'zfsBytes': 6 * _gib,
    'dockerBytes': 9 * _gib,
    'vmsBytes': 12 * _gib,
  },
  'temperatures': [
    {'chip': 'k10temp', 'kind': 'cpu', 'label': 'Tctl', 'celsius': 54.5},
    {'chip': 'k10temp', 'kind': 'cpu', 'label': 'Tccd1', 'celsius': 51},
    {'chip': 'nct6799', 'kind': 'board', 'label': 'SYSTIN', 'celsius': 33},
  ],
  'load': {'one': 3.12, 'five': 2.74, 'fifteen': 2.41},
  'network': [
    {'name': 'eth0', 'rxBytesPerSecond': rx, 'txBytesPerSecond': tx},
  ],
};

/// The [reading]th reading: CPU and network rise and fall in a slow wave.
SystemSnapshot demoReading(int reading) {
  final wave = math.sin(reading / 7) + 0.5 * math.sin(reading / 2.3);
  return SystemSnapshot.fromJson(
    demoSystemJson(cpu: 24 + 14 * wave, rx: (4.2 + 2.5 * wave) * 1e6, tx: (0.9 + 0.5 * wave) * 1e6),
  );
}

/// Three minutes of readings at the default pace, oldest first.
List<SystemSnapshot> demoHistory() => [
  for (var reading = 0; reading < SystemHistory.length; reading++) demoReading(reading),
];

Dashboard demoDashboard({SystemSnapshot? system}) => Dashboard(
  connected: true,
  capabilities: _capabilities(['system', 'array', 'disks', 'hardware', 'notifications']),
  system: system ?? SystemSnapshot.fromJson(demoSystemJson()),
  array: ArrayStatus.fromJson({
    'version': '7.2.4',
    'mdState': 'STARTED',
    'parity': {
      'action': null,
      'status': 'idle',
      'positionBytes': null,
      'sizeBytes': null,
      'progressPercent': null,
      'speedBytesPerSecond': null,
      'remainingSeconds': null,
    },
    'lastParityCheck': {
      'startedAt': '2026-11-30T02:00:00.000Z',
      'finishedAt': '2026-11-30T17:40:00.000Z',
      'errors': 0,
      'exitCode': 0,
    },
  }),
  disks: [
    for (final (slot, type, device, size, used, temp, spunDown) in [
      ('parity', 'Parity', 'sdb', 16 * _tb, 0, 38, false),
      ('disk1', 'Data', 'sdc', 16 * _tb, 11.2 * _tb, 36, false),
      ('disk2', 'Data', 'sdd', 16 * _tb, 9.7 * _tb, null, true),
      ('disk3', 'Data', 'sde', 12 * _tb, 4.1 * _tb, 35, false),
      ('cache', 'Cache', 'nvme0n1', 2 * _tb, 0.74 * _tb, 41, false),
    ])
      Disk.fromJson({
        'slot': slot,
        'id': 'EXAMPLE_$slot',
        'device': device,
        'type': type,
        'status': 'DISK_OK',
        'transport': type == 'Cache' ? 'nvme' : 'ata',
        'rotational': type != 'Cache',
        'sizeBytes': size,
        'spunDown': spunDown,
        'temperatureCelsius': temp,
        'errors': 0,
        'filesystem': type == 'Parity'
            ? null
            : {
                'type': type == 'Cache' ? 'btrfs' : 'xfs',
                'status': 'Mounted',
                'sizeBytes': size,
                'usedBytes': used.round(),
                'freeBytes': (size - used).round(),
              },
      }),
  ],
);

Json _container(String name, String state, String image, {String? status}) => {
  'id': name.hashCode.toRadixString(16).padLeft(12, '0'),
  'name': name,
  'image': image,
  'state': state,
  'status': status ?? (state == 'running' ? 'Up 13 days' : 'Exited (0) 3 days ago'),
  'health': status?.contains('healthy') ?? false ? 'healthy' : null,
  'createdAt': '2026-11-01T00:00:00.000Z',
  'network': 'bridge',
  'ports': <Object>[],
  'webUi': state == 'running' ? 'http://[IP]:8080/' : null,
  'iconUrl': null,
  'autostart': state == 'running',
  'managed': true,
};

Json _stats(String name, double cpu, double memory, double rx, double tx) => {
  'name': name,
  'cpuPercent': cpu,
  'memoryBytes': (memory * _gib).round(),
  'memoryLimitBytes': 64 * _gib,
  'rxBytesPerSecond': rx,
  'txBytesPerSecond': tx,
  'readBytesPerSecond': rx / 3,
  'writeBytesPerSecond': tx / 2,
};

const _containers = [
  ('plex', 'running', 'plexinc/pms-docker', 'Up 13 days (healthy)'),
  ('nextcloud', 'running', 'nextcloud', null),
  ('home-assistant', 'running', 'homeassistant/home-assistant', 'Up 6 days (healthy)'),
  ('immich-server', 'running', 'immich-app/immich-server', null),
  ('nginx-proxy-manager', 'running', 'jc21/nginx-proxy-manager', null),
  ('vaultwarden', 'running', 'vaultwarden/server', 'Up 13 days (healthy)'),
  ('qbittorrent', 'exited', 'linuxserver/qbittorrent', null),
  ('minecraft', 'exited', 'itzg/minecraft-server', null),
];

const _containerStats = {
  'plex': (38.4, 2.9, 310000.0, 5800000.0),
  'immich-server': (12.1, 1.8, 42000.0, 9000.0),
  'home-assistant': (4.2, 0.6, 18000.0, 12000.0),
  'nextcloud': (2.7, 0.9, 54000.0, 26000.0),
  'nginx-proxy-manager': (0.8, 0.2, 98000.0, 410000.0),
  'vaultwarden': (0.1, 0.05, 900.0, 1200.0),
};

/// A gentle wobble around 1 for the [reading]th reading; exactly 1 without one.
double _wobble(int? reading, int salt) =>
    reading == null ? 1 : 1 + 0.25 * math.sin(reading / 3 + salt * 1.3);

/// [states] replaces the containers' own, by name, as demo actions leave them.
DockerView demoDocker({Map<String, ContainerState> states = const {}, int? reading}) {
  final containers = [
    for (final (name, state, image, status) in _containers)
      if (states[name]?.name case final changed? when changed != state)
        DockerContainer.fromJson(
          _container(
            name,
            changed,
            image,
            status: changed == 'running' ? 'Up 2 seconds' : 'Exited (0) 2 seconds ago',
          ),
        )
      else
        DockerContainer.fromJson(_container(name, state, image, status: status)),
  ];
  return DockerView(
    capabilities: _capabilities(['docker']),
    containers: containers,
    stats: {
      for (final (index, container) in containers.indexed)
        if (container.isRunning)
          if (_containerStats[container.name] ?? (1.5, 0.4, 2000.0, 1000.0) case (
            final cpu,
            final memory,
            final rx,
            final tx,
          ))
            container.name: ContainerStats.fromJson(
              _stats(
                container.name,
                cpu * _wobble(reading, index),
                memory,
                rx * _wobble(reading, index + 5),
                tx * _wobble(reading, index + 9),
              ),
            ),
    },
  );
}

const _windows = '11111111-2222-4333-8444-555555555555';
const _ubuntu = '22222222-3333-4444-8555-666666666666';
const _haos = '33333333-4444-4555-8666-777777777777';

const _vms = [
  (_windows, 'Windows 11 Gaming', 'running', 8, 16),
  (_ubuntu, 'Ubuntu Server', 'running', 4, 8),
  (_haos, 'Home Assistant OS', 'paused', 2, 4),
  ('44444444-5555-4666-8777-888888888888', 'Debian Lab', 'shutoff', 2, 4),
  ('55555555-6666-4777-8888-999999999999', 'pfSense', 'shutoff', 2, 2),
];

const _vmStats = {_windows: (46.0, 13.1), _ubuntu: (7.5, 3.4)};

/// [states] replaces the VMs' own, by UUID, as demo actions leave them.
VmView demoVms({Map<String, VmState> states = const {}, int? reading}) {
  final vms = [
    for (final (uuid, name, state, vcpus, memory) in _vms)
      Vm.fromJson({
        'uuid': uuid,
        'name': name,
        'state': states[uuid]?.name ?? state,
        'autostart': state == 'running',
        'vcpus': vcpus,
        'memoryBytes': memory * _gib,
      }),
  ];
  return VmView(
    capabilities: _capabilities(['vms']),
    vms: vms,
    stats: {
      for (final (index, vm) in vms.indexed)
        if (vm.isRunning)
          if (_vmStats[vm.uuid] ?? (3.0, (vm.memoryBytes ?? 0) / _gib / 2) case (
            final cpu,
            final memory,
          ))
            vm.uuid: VmStats.fromJson({
              'uuid': vm.uuid,
              'cpuPercent': cpu * _wobble(reading, index),
              'memoryBytes': (memory * _gib).round(),
            }),
    },
  );
}

Hardware demoHardware() => Hardware.fromJson({
  'name': 'Tower',
  'unraidVersion': '7.2.4',
  'kernel': '6.12.24-Unraid',
  'cpu': {
    'model': 'AMD Ryzen 7 7700',
    'sockets': 1,
    'cores': 8,
    'threads': 16,
    'maxMhz': 5390,
    'minMhz': 545,
    'cacheKiB': {'l1d': 32, 'l1i': 32, 'l2': 1024, 'l3': 32768},
    'virtualization': 'AMD-V',
    'iommu': true,
    'coreThreads': [
      for (var core = 0; core < 8; core++) [core, core + 8],
    ],
  },
  'system': {'vendor': null, 'name': null},
  'board': {
    'vendor': 'ASRock',
    'name': 'B650M Pro RS',
    'biosVersion': '3.10',
    'biosDate': '09/12/2025',
  },
  'memory': {'totalBytes': 64 * _gib},
});

NotificationsView demoNotifications() => NotificationsView(
  capabilities: _capabilities(['notifications']),
  notifications: ServerNotifications.fromJson({
    'unread': [
      {
        'id': 'a.notify',
        'timestamp': '2026-12-04T09:00:00.000Z',
        'event': 'Unraid Status',
        'subject': 'Array health report [PASS]',
        'description': 'Array has 5 disks',
        'message': null,
        'importance': 'normal',
        'link': null,
      },
    ],
    'archived': const <Object>[],
  }),
);

/// A healthy reading; the sleeping disk is left asleep, as the agent would.
SmartReport demoSmart(String slot, DateTime now) {
  final disk = demoDashboard().disks!.where((disk) => disk.slot == slot).firstOrNull;
  if (disk == null || disk.spunDown) {
    return SmartReport(state: SmartState.standby, checkedAt: now, exitFlags: [], attributes: []);
  }
  final temperature = disk.temperatureCelsius?.toDouble();
  if (disk.transport == 'nvme') {
    return SmartReport(
      state: SmartState.ok,
      checkedAt: now,
      passed: true,
      exitCode: 0,
      exitFlags: const [],
      temperatureCelsius: temperature,
      powerOnHours: 6210,
      attributes: const [],
      nvmePercentageUsed: 3,
      nvmeMediaErrors: 0,
      nvmeCriticalWarning: 0,
    );
  }
  final hours = 15000 + slot.hashCode.abs() % 9000;
  return SmartReport(
    state: SmartState.ok,
    checkedAt: now,
    passed: true,
    exitCode: 0,
    exitFlags: const [],
    temperatureCelsius: temperature,
    powerOnHours: hours,
    attributes: [
      for (final (id, name, value, worst, threshold, raw) in [
        (1, 'Raw_Read_Error_Rate', 100, 100, 1, '0'),
        (5, 'Reallocated_Sector_Ct', 100, 100, 5, '0'),
        (9, 'Power_On_Hours', 98, 98, 0, '$hours'),
        (12, 'Power_Cycle_Count', 100, 100, 0, '41'),
        (194, 'Temperature_Celsius', 58, 52, 0, '${disk.temperatureCelsius}'),
        (197, 'Current_Pending_Sector', 100, 100, 0, '0'),
        (198, 'Offline_Uncorrectable', 100, 100, 0, '0'),
        (199, 'UDMA_CRC_Error_Count', 200, 200, 0, '0'),
      ])
        SmartAttribute(
          id: id,
          name: name,
          value: value,
          worst: worst,
          threshold: threshold,
          raw: raw,
        ),
    ],
  );
}

/// A few ordinary lines, as any container might print them.
ContainerLogs demoLogs(String name, DateTime now) {
  final lines = [
    (false, 'Starting $name'),
    (false, 'Loading configuration from /config'),
    (false, 'Listening on 0.0.0.0:8080'),
    (true, 'warning: no TLS certificate configured; serving plain HTTP behind the proxy'),
    (false, 'Health check passed'),
    (false, 'GET /api/health 200 3ms'),
    (false, 'Scheduled job "cleanup" finished in 412ms'),
    (false, 'GET /api/health 200 2ms'),
  ];
  return ContainerLogs(
    truncated: false,
    lines: [
      for (final (index, (isError, text)) in lines.indexed)
        LogLine(
          isError: isError,
          at: now.subtract(Duration(minutes: (lines.length - index) * 7)),
          text: text,
        ),
    ],
  );
}

/// What the demo's operator actions have changed, in memory only.
class DemoState {
  const DemoState({this.containers = const {}, this.vms = const {}});

  /// By container name.
  final Map<String, ContainerState> containers;

  /// By UUID.
  final Map<String, VmState> vms;
}

class Demo extends Notifier<DemoState> {
  /// Picks up where the seeded history ends.
  var _reading = SystemHistory.length;

  @override
  DemoState build() => const DemoState();

  /// A fresh start: the figures as first shown, and three minutes of history.
  void start() {
    state = const DemoState();
    _reading = SystemHistory.length;
    ref.read(systemHistoryProvider(demoServerId).notifier).seed(demoHistory());
  }

  int _next() => _reading++;

  ActionResult container(String name, ContainerAction action) {
    final before = demoDocker(states: state.containers).container(name);
    if (before == null) throw StateError('No container $name');
    final running = action != ContainerAction.stop;
    final changed = action == ContainerAction.restart || before.isRunning != running;
    state = DemoState(
      containers: {
        ...state.containers,
        name: running ? ContainerState.running : ContainerState.exited,
      },
      vms: state.vms,
    );
    return ActionResult(
      changed: changed,
      container: demoDocker(states: state.containers).container(name),
    );
  }

  VmActionResult vm(String uuid, VmAction action) {
    final before = demoVms(states: state.vms).vm(uuid);
    if (before == null) throw StateError('No VM $uuid');
    if (!before.allows(action)) return VmActionResult(changed: false, vm: before);
    final after = switch (action) {
      VmAction.start || VmAction.reboot || VmAction.resume => VmState.running,
      VmAction.pause => VmState.paused,
      VmAction.shutdown || VmAction.forceStop => VmState.shutoff,
    };
    state = DemoState(containers: state.containers, vms: {...state.vms, uuid: after});
    return VmActionResult(changed: true, vm: demoVms(states: state.vms).vm(uuid));
  }
}

final demoProvider = NotifierProvider<Demo, DemoState>(Demo.new);

/// Reading numbers at the chosen pace, the first at once. Cancelling the
/// subscription, as disposing the provider does, stops the timer.
Stream<int> _readings(Ref ref) async* {
  final demo = ref.read(demoProvider.notifier);
  final pace = ref.read(preferencesProvider).value?.refreshMs ?? defaultRefreshMs;
  yield demo._next();
  yield* Stream<int>.periodic(Duration(milliseconds: pace), (_) => demo._next());
}

Stream<Dashboard> demoDashboardStream(Ref ref) =>
    _readings(ref).map((reading) => demoDashboard(system: demoReading(reading)));

Stream<DockerView> demoDockerStream(Ref ref) {
  final states = ref.watch(demoProvider).containers;
  return _readings(ref).map((reading) => demoDocker(states: states, reading: reading));
}

Stream<VmView> demoVmsStream(Ref ref) {
  final states = ref.watch(demoProvider).vms;
  return _readings(ref).map((reading) => demoVms(states: states, reading: reading));
}

Stream<Overview> demoOverviewStream(Ref ref) {
  final state = ref.watch(demoProvider);
  return _readings(ref).map(
    (reading) => Overview(
      dashboard: demoDashboard(system: demoReading(reading)),
      docker: demoDocker(states: state.containers, reading: reading),
      vms: demoVms(states: state.vms, reading: reading),
    ),
  );
}
