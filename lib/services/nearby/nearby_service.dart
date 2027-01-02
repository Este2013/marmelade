import 'dart:async';
import 'dart:io';
import 'dart:typed_data' show Uint8List;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../app/providers.dart';
import '../../app/storage_paths.dart';
import '../../core/logging/app_log.dart';
import '../../core/os/platform_support.dart';
import '../../data/db/database.dart';
import '../../data/nearby/bundle_subset.dart';
import '../../data/nearby/incoming_songs.dart';
import '../../data/nearby/library_comparison.dart';
import '../../data/nearby/shared_catalog.dart';
import '../../data/nearby/snapshot_reader.dart';
import '../../data/nearby/song_editor.dart';
import '../../data/nearby/song_file.dart';
import '../../data/nearby/song_remover.dart';
import '../../data/repositories/settings_repository.dart';
import '../../data/transfer/transfer_bundle.dart' show TransferBundle;
import 'device_certificate.dart';
import 'nearby_client.dart';
import 'nearby_device.dart';
import 'nearby_discovery.dart';
import 'nearby_links.dart';
import 'nearby_protocol.dart';
import 'nearby_server.dart';
import 'pairing.dart';

/// Songs another device is sending here.
class NearbyArrival {
  const NearbyArrival({required this.device, required this.songs, this.result, this.ended = false});

  final PairedDevice device;
  final IncomingSongs songs;
  final IncomingResult? result;
  final bool ended;
}

/// Another device that connected to this one.
class NearbyVisitor {
  const NearbyVisitor({
    required this.device,
    required this.visit,
    this.isSlow = false,
    this.isLost = false,
    this.status = const NearbyStatus(),
  });

  final PairedDevice device;
  final String visit;
  final bool isSlow;

  /// Nothing has come from it for longer than it should take.
  final bool isLost;

  /// What it last said that it is doing.
  final NearbyStatus status;
}

enum NearbyEnding {
  /// Somebody there stopped a transfer.
  transfer,

  /// Somebody there ended the connection.
  connection,

  /// It went away and did not come back.
  lost,

  /// See [NearbyNotice.problem].
  problem,
}

/// Something that ended without the person here asking for it.
class NearbyNotice {
  const NearbyNotice(this.device, this.ending, [this.problem]);

  final String device;
  final NearbyEnding ending;
  final NearbyProblem? problem;
}

class NearbyState {
  const NearbyState({
    this.isReady = false,
    this.name = '',
    this.found = const [],
    this.paired = const [],
    this.addresses = const [],
    this.folder,
    this.subfolders = true,
    this.request,
    this.arrival,
    this.visitor,
    this.notice,
    this.wifi,
    this.bluetooth,
    this.peers = const [],
  });

  /// Whether other devices can find this one.
  final bool isReady;
  final String name;
  final List<FoundDevice> found;
  final List<PairedDevice> paired;

  /// Where this device can be reached, for typing in on the other one.
  final List<String> addresses;

  /// Where received songs go. Null when there is nowhere yet.
  final LibraryFolder? folder;

  /// Whether they get a subfolder there for each device they come from.
  final bool subfolders;

  /// Somebody asking to be paired.
  final PairingRequest? request;
  final NearbyArrival? arrival;
  final NearbyVisitor? visitor;
  final NearbyNotice? notice;

  /// The network this device made for another one, while there is one.
  final OwnWifi? wifi;

  /// Null until somebody wanted to use it.
  final BluetoothStatus? bluetooth;
  final List<BluetoothPeer> peers;

  NearbyState copyWith({
    bool? isReady,
    String? name,
    List<FoundDevice>? found,
    List<PairedDevice>? paired,
    List<String>? addresses,
    LibraryFolder? Function()? folder,
    bool? subfolders,
    PairingRequest? Function()? request,
    NearbyArrival? Function()? arrival,
    NearbyVisitor? Function()? visitor,
    NearbyNotice? Function()? notice,
    OwnWifi? Function()? wifi,
    BluetoothStatus? Function()? bluetooth,
    List<BluetoothPeer>? peers,
  }) =>
      NearbyState(
        isReady: isReady ?? this.isReady,
        name: name ?? this.name,
        found: found ?? this.found,
        paired: paired ?? this.paired,
        addresses: addresses ?? this.addresses,
        folder: folder == null ? this.folder : folder(),
        subfolders: subfolders ?? this.subfolders,
        request: request == null ? this.request : request(),
        arrival: arrival == null ? this.arrival : arrival(),
        visitor: visitor == null ? this.visitor : visitor(),
        notice: notice == null ? this.notice : notice(),
        wifi: wifi == null ? this.wifi : wifi(),
        bluetooth: bluetooth == null ? this.bluetooth : bluetooth(),
        peers: peers ?? this.peers,
      );
}

final nearbyProvider = NotifierProvider<NearbyService, NearbyState>(NearbyService.new);

/// Where songs are put together before they go in the library.
final nearbyStagingProvider = FutureProvider<Directory>(
  (ref) async => Directory(p.join((await StoragePaths.appSupport()).path, 'nearby')),
);

/// The nearby devices, for the app: listens and looks around while the page for
/// it is open or something goes on between two devices, and keeps the devices
/// that were paired.
class NearbyService extends Notifier<NearbyState> implements NearbyHost {
  DeviceCertificate? _certificate;
  String _id = '';
  NearbyServer? _server;
  NearbyDiscovery? _discovery;
  Timer? _arrivalTick;
  Timer? _addressTick;
  var _isOpen = false;

  /// The connection this device opened, which goes on without the page.
  NearbySession? _session;

  /// Visits that were ended, here or there. What is still on its way from one
  /// does not bring it back, and is told that it is over.
  final _ended = <String>{};
  Timer? _visitTick;
  var _heardAt = DateTime(0);

  /// Until when it listens on, though nothing goes on any more.
  Timer? _linger;

  late NearbyLinks _links;

  SettingsRepository get _settings => ref.read(settingsRepositoryProvider);

  @override
  NearbyState build() {
    _links = ref.watch(nearbyLinksProvider);
    ref.onDispose(() {
      unawaited(_session?.close(quietly: true));
      unawaited(_stop());
    });
    return const NearbyState();
  }

  // ----------------------------------------------------------- open and close

  /// The page is on screen: be found, and look for others.
  Future<void> open() async {
    if (_isOpen) return;
    _isOpen = true;
    final identity = await ref.read(machineIdentityProvider.future);
    _id = identity.machineId;
    final certificate = _certificate ??= await _loadCertificate();
    final paired = PairedDevice.decodeAll(await _settings.get(SettingKeys.nearbyDevices, ''));
    final name = await _nameOf(identity.machineName);
    final folder = await _pickFolder();
    final subfolders = await _settings.get(SettingKeys.nearbySubfolder, true);
    if (!_isOpen || !ref.mounted) return;
    state = state.copyWith(name: name, paired: paired, folder: () => folder, subfolders: subfolders);

    final server = _server ??= NearbyServer(host: this, certificate: certificate);
    await server.start();
    if (!_isOpen) return _stop();
    final addresses = await _addresses(server);
    if (!_isOpen || !ref.mounted) return;
    await hearNearbyDevices(true);
    await _stayAwake();
    // It may have gone on without the page.
    if (_discovery != null) {
      state = state.copyWith(isReady: true, addresses: addresses);
      return;
    }
    _discovery = NearbyDiscovery(
      me: intro,
      port: server.port,
      onChange: (found) {
        if (ref.mounted) state = state.copyWith(found: found);
      },
    );
    unawaited(_discovery!.start());
    state = state.copyWith(isReady: true, addresses: addresses);
    // A network can be joined while the page is open.
    _addressTick = Timer.periodic(const Duration(seconds: 3), (_) => unawaited(_lookAtAddresses()));
    await _listenQuietly();
  }

  static Future<List<String>> _addresses(NearbyServer server) async => [
        for (final address in await NearbyDiscovery.addresses())
          server.port == NearbyProtocol.port ? address.address : '${address.address}:${server.port}',
      ];

  Future<void> _lookAtAddresses() async {
    final server = _server;
    if (server == null || !server.isRunning) return;
    final now = await _addresses(server);
    if (ref.mounted && _server == server && !listEquals(now, state.addresses)) state = state.copyWith(addresses: now);
  }

  // ----------------------------------------------------- without a shared Wi-Fi

  bool get canMakeWifi => _links.canMakeWifi;
  bool get hasBluetooth => _links.hasBluetooth;

  /// Makes a Wi-Fi network for another device to join. Throws an
  /// [OwnWifiException]. It ends with the page.
  Future<void> startWifi() async {
    final made = await _links.startWifi(onStopped: () {
      if (ref.mounted) state = state.copyWith(wifi: () => null);
    });
    if (_server == null || !ref.mounted) return _links.stopWifi();
    state = state.copyWith(wifi: () => made);
  }

  Future<void> stopWifi() async {
    await _links.stopWifi();
    if (ref.mounted) state = state.copyWith(wifi: () => null);
  }

  /// Reachable over Bluetooth from the start, where that takes no asking.
  Future<void> _listenQuietly() async {
    if (!_links.hasBluetooth) return;
    try {
      if (await _links.bluetoothStatus() == BluetoothStatus.ready) await _listen();
    } catch (error, stack) {
      // Wi-Fi is what counts.
      AppLog.instance.warn('not reachable over Bluetooth', tag: 'nearby', error: error, stack: stack);
    }
  }

  Future<void> _listen() async {
    final server = _server;
    if (server == null || !server.isRunning) return;
    await _links.listenBluetooth(server.port);
    if (_server == null) await _links.stopBluetooth();
  }

  /// Looks which devices can be reached over Bluetooth, and can be reached itself.
  Future<void> lookOverBluetooth() async {
    final status = await _links.bluetoothStatus(ask: true);
    final peers = status == BluetoothStatus.ready ? await _links.bluetoothDevices() : const <BluetoothPeer>[];
    if (ref.mounted) {
      state = state.copyWith(
        bluetooth: () => status,
        peers: [...peers]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase())),
      );
    }
    if (status == BluetoothStatus.ready) await _listenQuietly();
  }

  Future<void> openBluetoothSettings() => _links.openBluetoothSettings();

  /// Finds out whether Marmelade answers on that device.
  Future<FoundDevice> callOverBluetooth(BluetoothPeer peer) async {
    final int port;
    try {
      port = await _links.connectBluetooth(peer.address);
    } on Exception catch (error) {
      throw NearbyException(NearbyProblem.unreachable, '$error');
    }
    return _whoIsAt('127.0.0.1', port, isSlow: true);
  }

  /// The page was closed. Songs that are arriving still do.
  Future<void> close() async {
    _isOpen = false;
    if (!ref.mounted) return;
    state.request?.decline();
    await _stayAwake();
    await _rest();
  }

  /// Whether something goes on that does not end with the page.
  bool get _goesOn =>
      _session != null ||
      state.visitor != null ||
      (state.arrival != null && !state.arrival!.ended) ||
      (_linger?.isActive ?? false);

  /// Stops listening once nobody needs it any more, [after] some time.
  Future<void> _rest({Duration? after}) async {
    if (after != null) {
      _linger?.cancel();
      _linger = Timer(after, () => unawaited(_rest()));
    }
    if (ref.mounted && !_isOpen && !_goesOn) await _stop();
  }

  /// A phone that dozes off drops the connection. That only matters while
  /// somebody looks at the page or something is on its way.
  Future<void> _stayAwake() async {
    final isNeeded = _isOpen ||
        (_session?.isBusy ?? false) ||
        (ref.mounted && ((state.visitor?.status.isBusy ?? false) || (state.arrival != null && !state.arrival!.ended)));
    if (isNeeded == _isAwake) return;
    _isAwake = isNeeded;
    await keepScreenOn(isNeeded);
  }

  var _isAwake = false;

  Future<void> _stop() async {
    _arrivalTick?.cancel();
    _addressTick?.cancel();
    _visitTick?.cancel();
    _linger?.cancel();
    _discovery?.stop();
    _discovery = null;
    final server = _server;
    _server = null;
    if (server == null) return;
    await hearNearbyDevices(false);
    await _stayAwake();
    await server.stop();
    // Unless the page was opened again meanwhile, which uses them.
    if (_server == null) {
      if (_links.canMakeWifi) await _links.stopWifi();
      if (_links.hasBluetooth) await _links.stopBluetooth();
    }
    // The page may be open again by now.
    if (ref.mounted && _server == null) {
      state = state.copyWith(
        isReady: false,
        found: const [],
        // How it went is still to be seen.
        arrival: () => state.arrival?.ended ?? false ? state.arrival : null,
        visitor: () => null,
        request: () => null,
        wifi: () => null,
        bluetooth: () => null,
        peers: const [],
      );
    }
  }

  /// For the app closing: what came so far is added first.
  Future<void> shutdown() async {
    _isOpen = false;
    final session = _session;
    _session = null;
    await session?.close();
    await _stop();
  }

  // ----------------------------------------------------- what goes on, and ends

  /// Keeps the other side waiting this long for the news that it is over.
  static Duration _farewell(bool isSlow) => Duration(seconds: isSlow ? 60 : 20);

  static const _givesUpAfter = Duration(minutes: 10);

  void _closed(NearbySession session) {
    if (!identical(_session, session)) return;
    _session = null;
    unawaited(_stayAwake().then((_) => _rest()));
  }

  /// Something about a connection of this device that the person did not ask for.
  void tell(NearbyNotice notice) {
    if (ref.mounted) state = state.copyWith(notice: () => notice);
  }

  void dismissNotice() => state = state.copyWith(notice: () => null);

  @override
  bool isEnded(String visit) => _ended.contains(visit);

  @override
  void heard(PairedDevice device, String visit, {required bool isSlow, NearbyStatus? status}) {
    if (!ref.mounted) return;
    final known = state.visitor;
    final now = DateTime.now();
    if (known != null && known.visit != visit && known.device.id != device.id && !known.isLost) return;
    _heardAt = now;
    if (known?.visit == visit && status == null && !known!.isLost) return;
    final isNew = known?.visit != visit;
    state = state.copyWith(
      visitor: () => NearbyVisitor(
        device: device,
        visit: visit,
        isSlow: isSlow,
        status: status ?? (isNew ? const NearbyStatus() : known!.status),
      ),
      // Of something before this one.
      notice: isNew || (status?.isBusy ?? false)
          ? () => null
          : status?.stopped ?? false
              ? () => NearbyNotice(device.name, NearbyEnding.transfer)
              : null,
    );
    unawaited(_stayAwake());
    if (_visitTick?.isActive ?? false) return;
    _visitTick = Timer.periodic(const Duration(seconds: 1), (_) => _lookAtVisitor());
  }

  void _lookAtVisitor() {
    final visitor = ref.mounted ? state.visitor : null;
    if (visitor == null) return _visitTick?.cancel();
    final silence = DateTime.now().difference(_heardAt);
    if (silence > _givesUpAfter) {
      state = state.copyWith(visitor: () => null, notice: () => NearbyNotice(visitor.device.name, NearbyEnding.lost));
      unawaited(_stayAwake().then((_) => _rest()));
    } else if (!visitor.isLost && silence > Duration(seconds: visitor.isSlow ? 60 : 10)) {
      state = state.copyWith(
        visitor: () => NearbyVisitor(
          device: visitor.device,
          visit: visitor.visit,
          isSlow: visitor.isSlow,
          isLost: true,
          status: visitor.status,
        ),
      );
    }
  }

  @override
  void left(PairedDevice device, String visit) {
    _ended.add(visit);
    if (!ref.mounted || state.visitor?.visit != visit) return;
    state = state.copyWith(visitor: () => null, notice: () => NearbyNotice(device.name, NearbyEnding.connection));
    // Later, since the server is still writing its answer.
    unawaited(_stayAwake().then((_) => _rest(after: const Duration(seconds: 3))));
  }

  /// Ends what another device started here. It is told when it asks the next time.
  Future<void> stopVisit() async {
    final visitor = state.visitor;
    final device = visitor?.device ?? state.arrival?.device;
    if (device == null) return;
    if (visitor != null) _ended.add(visitor.visit);
    state = state.copyWith(visitor: () => null, notice: () => null);
    await _server?.endIncoming(device);
    // They know that they stopped it.
    if (state.arrival?.result case final result? when result.isCut && result.songs == 0) dismissArrival();
    await _stayAwake();
    await _rest(after: _farewell(visitor?.isSlow ?? false));
  }

  Future<DeviceCertificate> _loadCertificate() async {
    final stored = DeviceCertificate.decode(await _settings.get(SettingKeys.nearbyCertificate, ''));
    if (stored != null) return stored;
    final made = await DeviceCertificate.create();
    await _settings.set(SettingKeys.nearbyCertificate, made.encode());
    return made;
  }

  /// Every Android phone calls itself "localhost", so the model is shown until
  /// somebody gives it a name.
  static Future<String> _nameOf(String machineName) async =>
      Platform.isAndroid && machineName == 'localhost' ? (await describeDevice()).split(',').first : machineName;

  // ----------------------------------------------------------------- folders

  /// The folder picked for it, or else the first that takes new music.
  Future<LibraryFolder?> _pickFolder() async {
    final db = ref.read(databaseProvider);
    final wanted = await _settings.get(SettingKeys.nearbyFolder, '');
    final folders = [
      for (final folder in await db.select(db.libraryFolders).get())
        if (folder.enabled) folder,
    ]..sort((a, b) => (b.path == wanted ? 1 : 0) - (a.path == wanted ? 1 : 0));
    for (final folder in folders) {
      if (await _takesMusic(folder.path)) return folder;
    }
    return null;
  }

  /// Where received songs go, see [NearbyState.folder].
  LibraryFolder? get folder => state.folder;

  /// A folder of the app's own among the phone's music, for a phone whose other
  /// music folders cannot be added to.
  Future<void> makeFolder() async {
    final folder = Directory('/storage/emulated/0/Music/Marmelade');
    await folder.create(recursive: true);
    await ref.read(indexProgressProvider.notifier).addFolder(folder.path);
    await refreshFolder();
  }

  Future<void> useFolder(LibraryFolder folder) async {
    await _settings.set(SettingKeys.nearbyFolder, folder.path);
    await refreshFolder();
  }

  Future<void> useSubfolders(bool on) async {
    state = state.copyWith(subfolders: on);
    await _settings.set(SettingKeys.nearbySubfolder, on);
  }

  /// Looks again after a folder was added.
  Future<void> refreshFolder() async {
    final folder = await _pickFolder();
    if (ref.mounted) state = state.copyWith(folder: () => folder);
  }

  /// Tried rather than asked: Android lets an app add music to some folders and
  /// not to others, and only says so when it does.
  static Future<bool> _takesMusic(String folder) async {
    final file = File(p.join(folder, 'marmelade ${DateTime.now().millisecondsSinceEpoch}.mp3'));
    try {
      if (!await Directory(folder).exists()) return false;
      await file.writeAsBytes(const [0]);
      await file.delete();
      return true;
    } on FileSystemException {
      return false;
    }
  }

  // ----------------------------------------------------------------- devices

  FoundDevice? foundAs(PairedDevice device) => state.found.where((f) => f.intro.id == device.id).firstOrNull;

  Future<void> _keep(List<PairedDevice> devices) async {
    await _settings.set(SettingKeys.nearbyDevices, PairedDevice.encodeAll(devices));
    if (ref.mounted) state = state.copyWith(paired: devices);
  }

  Future<void> forget(PairedDevice device) => _keep([...state.paired]..removeWhere((d) => d.id == device.id));

  /// Finds out who is at an address somebody typed.
  Future<FoundDevice> lookAt(String typed) async {
    final uri = Uri.tryParse('nearby://${typed.trim()}');
    if (uri == null || uri.host.isEmpty) throw const NearbyException(NearbyProblem.unreachable);
    return _whoIsAt(uri.host, uri.hasPort ? uri.port : NearbyProtocol.port);
  }

  Future<FoundDevice> _whoIsAt(String host, int port, {bool isSlow = false}) async {
    final client = NearbyClient.stranger(host: host, port: port, me: intro, isSlow: isSlow);
    try {
      return FoundDevice(await client.hello(), host, port, DateTime.now(), isSlow: isSlow);
    } finally {
      client.close();
    }
  }

  Future<PairedDevice> pair(
    FoundDevice device,
    Future<({bool isMine})?> Function(DeviceIntro them, String code) onCode,
  ) async {
    final client =
        NearbyClient.stranger(host: device.host, port: device.port, me: intro, isSlow: device.isSlow);
    try {
      var paired = await client.pair(onCode);
      // That address leads there only for now.
      if (device.isSlow) paired = paired.at(null);
      await remember(paired);
      return paired;
    } finally {
      client.close();
    }
  }

  /// Reads both libraries and compares them. Goes [through] a way somebody picked,
  /// or else over the network.
  Future<NearbySession> connect(PairedDevice device, {FoundDevice? through}) async {
    if (through != null && through.isSlow) {
      return _begin(NearbySession._(this, device.at(device.address, name: through.intro.name), through));
    }
    final found = through ?? foundAs(device);
    final (host, port) = switch ((found, device.address?.split(':'))) {
      (final found?, _) => (found.host, found.port),
      (_, [final host, final port]) => (host, int.tryParse(port) ?? NearbyProtocol.port),
      _ => throw const NearbyException(NearbyProblem.unreachable),
    };
    // A quick try first, so a device that is off is not waited for.
    final probe = NearbyClient.paired(device, host: host, port: port, me: intro);
    final DeviceIntro there;
    try {
      there = await probe.hello();
    } finally {
      probe.close();
    }
    final known = device.at('$host:$port', name: there.name);
    return _begin(NearbySession._(this, known, FoundDevice(there, host, port, DateTime.now())));
  }

  Future<NearbySession> _begin(NearbySession session) async {
    try {
      await session.compare();
    } catch (_) {
      unawaited(session.close());
      rethrow;
    }
    await _session?.close();
    _session = session;
    state = state.copyWith(notice: () => null);
    await remember(session.device);
    return session;
  }

  Future<LibrarySnapshot> snapshot() async => SnapshotReader(
        db: ref.read(databaseProvider),
        exporter: ref.read(libraryExporterProvider),
      ).read(await ref.read(machineIdentityProvider.future));

  // -------------------------------------------------------------------- host

  @override
  DeviceIntro get intro => DeviceIntro(
        id: _id,
        name: state.name,
        platform: Platform.operatingSystem,
        fingerprint: _certificate?.fingerprint ?? '',
        settles: true,
        edits: true,
        follows: true,
      );

  @override
  PairedDevice? pairedWith(String id) => state.paired.where((d) => d.id == id).firstOrNull;

  @override
  Future<void> remember(PairedDevice device) => _keep([
        for (final d in state.paired)
          if (d.id != device.id) d,
        device,
      ]);

  @override
  Future<LibrarySnapshot> libraryFor(PairedDevice device) async {
    final all = await snapshot();
    return LibrarySnapshot(
      bundle: bundleFor(all.bundle, {for (final t in all.bundle.tracks) t.id}, personal: device.isMine),
      files: all.files,
    );
  }

  @override
  Future<File?> artwork(String sha) async {
    final db = ref.read(databaseProvider);
    final image = await (db.select(db.images)..where((i) => i.sha256.equals(sha))).getSingleOrNull();
    if (image == null) return null;
    final file = ref.read(artStoreProvider).fileFor(image.storedPath);
    return await file.exists() ? file : null;
  }

  @override
  Future<IncomingSongs> receive(LibrarySnapshot from, PairedDevice device, {Settles settles = Settles.nothing}) async {
    if (from.files.isNotEmpty && state.folder == null) throw const NearbyException(NearbyProblem.noFolder);
    final songs = await prepare(from, device, settles: settles);
    state = state.copyWith(arrival: () => NearbyArrival(device: device, songs: songs));
    unawaited(_stayAwake());
    _arrivalTick?.cancel();
    _arrivalTick = Timer.periodic(const Duration(milliseconds: 500), (_) {
      if (state.arrival case final arrival?) {
        state = state.copyWith(arrival: () => NearbyArrival(device: arrival.device, songs: arrival.songs));
      }
    });
    return songs;
  }

  SongRemover get remover => SongRemover(db: ref.read(databaseProvider), delete: deleteMusicFiles);

  SongEditor get _editor => SongEditor(edit: ref.read(editRepositoryProvider), delete: deleteMusicFiles);

  @override
  Future<bool> changeSong(int id, SongChanges changes) => _editor.change(id, changes);

  @override
  Future<bool> deleteSong(int id, SongFile file) => _editor.deleteForGood(id, file);

  Future<IncomingSongs> prepare(LibrarySnapshot from, PairedDevice device, {Settles settles = Settles.nothing}) async => IncomingSongs(
        db: ref.read(databaseProvider),
        importer: ref.read(libraryImporterProvider),
        from: from,
        isMine: device.isMine,
        folder: state.folder,
        staging: await ref.read(nearbyStagingProvider.future),
        pairs: LibraryComparison.of(await snapshot(), from).pairs,
        settles: settles,
        subfolder: state.subfolders ? 'transfer_from_${device.name}' : null,
        onPlaced: (path) => unawaited(announceMusicFile(path)),
      );

  @override
  void received(IncomingSongs songs, PairedDevice device, IncomingResult? result) {
    _arrivalTick?.cancel();
    AppLog.instance.info('songs received', tag: 'nearby', fields: {'songs': result?.songs, 'failed': result?.failed});
    if (!ref.mounted) return;
    state = state.copyWith(
      arrival: () => NearbyArrival(device: device, songs: songs, result: result, ended: true),
    );
    // Later, since the server is still writing its answer.
    unawaited(_stayAwake());
    if (!_isOpen) unawaited(_rest(after: const Duration(seconds: 5)));
  }

  void dismissArrival() => state = state.copyWith(arrival: () => null);

  @override
  void asked(PairingRequest request) {
    // Without the page nobody could answer.
    if (!ref.mounted || !_isOpen) return request.decline();
    state = state.copyWith(request: () => request);
    unawaited(request.closed.then((_) {
      if (ref.mounted && identical(state.request, request)) state = state.copyWith(request: () => null);
    }));
  }
}

/// A connection to a paired device, from the side that opened it.
class NearbySession {
  NearbySession._(this._service, this.device, this._way) {
    _client = _connect();
  }

  final NearbyService _service;
  final PairedDevice device;
  FoundDevice _way;

  /// Whether a song is on its way to be listened to.
  var _isListening = false;

  /// Whether it goes over Bluetooth, where a song takes most of a minute.
  bool get isSlow => _way.isSlow;
  late NearbyClient _client;

  late LibrarySnapshot here;
  late LibrarySnapshot there;
  late LibraryComparison comparison;

  /// Tells this connection from one before it.
  final _visit = Pairing.newNonce();

  /// What the other device is told that goes on here.
  NearbyStatus Function() status = () => const NearbyStatus();

  /// Whether something is on its way, which should not be slept through.
  bool get isBusy => status().isBusy;
  void busyChanged() => unawaited(_service._stayAwake());

  NearbyClient _connect({String? host, int? port}) => NearbyClient.paired(
        device,
        host: host ?? _way.host,
        port: port ?? _way.port,
        me: _service.intro,
        isSlow: _way.isSlow,
        visit: _visit,
      );

  Future<DeviceIntro> _ask(NearbyClient client) async {
    if (!_way.intro.follows) return client.hello();
    final stopped = _hasStopped;
    final intro = await client.here(stopped ? const NearbyStatus(stopped: true) : status());
    if (stopped) _hasStopped = false;
    return intro;
  }

  /// What no asking again will change.
  static bool isFinal(NearbyProblem problem) =>
      const {NearbyProblem.notPaired, NearbyProblem.otherVersion, NearbyProblem.stopped}.contains(problem);

  /// Whether the other device answers right now. Looks where it was, and then
  /// where it has been heard since. [isIdle] says that nothing else is going on
  /// between the two. Null when it cannot be asked now. Throws when it does not
  /// want to have to do with this device any more.
  Future<bool?> answers({required bool isIdle}) async {
    if (isSlow) {
      // The one connection there is has something better to do.
      if (!isIdle || _isListening) return null;
      final client = _client;
      try {
        final intro = await _ask(client);
        _way = FoundDevice(intro, _way.host, _way.port, DateTime.now(), isSlow: true);
        return true;
      } on NearbyException catch (error) {
        if (isFinal(error.problem)) rethrow;
        // What was given up on would stay in the way of the next one.
        if (identical(client, _client)) cancel();
        return false;
      }
    }
    final heard = _service.foundAs(device);
    for (final (host, port) in {(_way.host, _way.port), if (heard != null) (heard.host, heard.port)}) {
      final client = _connect(host: host, port: port);
      try {
        final intro = await _ask(client);
        final moved = host != _way.host || port != _way.port;
        // What is under way finds out for itself that it lost its connection.
        if (moved && !isIdle) return false;
        _way = FoundDevice(intro, host, port, DateTime.now());
        if (moved) cancel();
        return true;
      } on NearbyException catch (error) {
        if (isFinal(error.problem)) rethrow;
        // Not there, then.
      } finally {
        client.close();
      }
    }
    return false;
  }

  Future<void> compare() async {
    there = await _client.library();
    await compareHere();
  }

  /// Compares with what the other device had when it was last asked.
  Future<void> compareHere() async {
    here = await _service.snapshot();
    comparison = LibraryComparison.of(here, there);
    inCommon = device.isMine ? const [] : SharedCatalog.of(here.bundle, there.bundle);
    conflicts = device.isMine ? SharedCatalog.conflicts(here.bundle, there.bundle, shared) : const [];
  }

  /// Songs whose file is on both devices, as their id and ours.
  Map<int, int> get shared => {
        for (final MapEntry(key: theirs, value: ours) in comparison.pairs.entries)
          if (there.files.containsKey(theirs) && here.files.containsKey(ours)) theirs: ours,
      };

  Future<IncomingResult> get(Set<int> theirs, {void Function(NearbyProgress)? onProgress}) async {
    if (_service.folder == null) throw const NearbyException(NearbyProblem.noFolder);
    return _client.fetch(await _service.prepare(_part(there, theirs), device), onProgress: onProgress);
  }

  Future<IncomingResult> send(Set<int> ours, {void Function(NearbyProgress)? onProgress}) async {
    final result = await _client.send(_part(here, ours), artwork: _service.artwork, onProgress: onProgress);
    AppLog.instance.info('songs sent to a nearby device', tag: 'nearby', fields: {'songs': result.songs, 'failed': result.failed});
    return result;
  }

  /// Has each device learn what the other knows about the songs on both.
  Future<IncomingResult> share() async {
    final both = shared;
    LibrarySnapshot about(LibrarySnapshot all, Iterable<int> ids) =>
        LibrarySnapshot(bundle: bundleFor(all.bundle, ids.toSet(), personal: device.isMine), files: const {});
    final here = await _client.fetch(await _service.prepare(about(there, both.keys), device));
    final there_ = await _client.send(about(this.here, both.values), artwork: _service.artwork);
    AppLog.instance.info('details shared with a nearby device', tag: 'nearby', fields: {
      'songsHere': here.updated,
      'songsThere': there_.updated,
    });
    return IncomingResult(
      updated: here.updated + there_.updated,
      albums: here.albums + there_.albums,
      artists: here.artists + there_.artists,
    );
  }

  /// The artists and albums both have, where the other device says more or
  /// something else.
  late List<SharedEntry> inCommon;

  /// The songs, albums and artists on both that somebody's two devices say
  /// something different about.
  late List<SharedEntry> conflicts;

  /// Whether the other device can be told what is right. An older version of the
  /// app only ever keeps its own.
  bool get canSettleThere => device.isMine && _way.intro.settles;

  /// Settles what was picked of [conflicts]: [theirs] is right for those that
  /// change here, [ours] for those that change there.
  Future<IncomingResult> settle({
    required Map<SharedEntry, Set<SharedField>> theirs,
    required Map<SharedEntry, Set<SharedField>> ours,
  }) async {
    // Read before the first change, so both halves are about the same thing.
    final hereWas = here.bundle;
    final thereWas = there.bundle;
    LibrarySnapshot only(TransferBundle bundle) => LibrarySnapshot(bundle: bundle, files: const {});
    for (final (settles, pick) in [
      (Settles.catalog, SharedCatalog.taking),
      (Settles.songs, SharedCatalog.takingSongs),
    ]) {
      final isSongs = settles == Settles.songs;
      final forHere = {for (final e in theirs.entries) if ((e.key.kind == SharedKind.song) == isSongs) e.key: e.value};
      final forThere = {
        for (final e in ours.entries)
          if ((e.key.kind == SharedKind.song) == isSongs) e.key.swapped: e.value,
      };
      if (forHere.isNotEmpty) {
        await _client.fetch(await _service.prepare(only(pick(hereWas, thereWas, forHere)), device, settles: settles));
      }
      if (forThere.isNotEmpty) {
        await _client.send(only(pick(thereWas, hereWas, forThere)), artwork: _service.artwork, settles: settles);
      }
    }
    AppLog.instance.info('settled with a nearby device', tag: 'nearby', fields: {
      'here': theirs.values.fold<int>(0, (sum, fields) => sum + fields.length),
      'there': ours.values.fold<int>(0, (sum, fields) => sum + fields.length),
    });
    final all = {...theirs.keys, ...ours.keys};
    int count(SharedKind kind) => all.where((e) => e.kind == kind).length;
    return IncomingResult(
      updated: count(SharedKind.song),
      albums: count(SharedKind.album),
      artists: count(SharedKind.artist),
    );
  }

  /// Takes what was picked of [inCommon]. The other device is not changed.
  Future<IncomingResult> take(Map<SharedEntry, Set<SharedField>> picked) async {
    final from = LibrarySnapshot(bundle: SharedCatalog.taking(here.bundle, there.bundle, picked), files: const {});
    await _client.fetch(await _service.prepare(from, device, settles: Settles.catalog));
    int count(bool albums) => picked.entries.where((e) => e.key.isAlbum == albums && e.value.isNotEmpty).length;
    return IncomingResult(albums: count(true), artists: count(false));
  }

  Future<Uint8List?> theirPicture(String sha) => _client.picture(sha);
  Future<File?> ourPicture(String sha) => _service.artwork(sha);

  /// Whether songs on the other device can be corrected and deleted from here.
  bool get canEditThere => device.isMine && _way.intro.edits;

  /// Corrects a song on one of the two devices. Whether it was still there.
  Future<bool> edit(int id, SongChanges changes, {required bool there}) =>
      there ? _client.change(id, changes) : _service.changeSong(id, changes);

  /// Deletes a song from one of the two devices for good. Whether it is gone.
  Future<bool> delete(int id, {required bool there}) =>
      there ? _client.delete(id) : _service.deleteSong(id, here.files[id]!);

  /// Gets a song of the other device to listen to, written to [to]. Ends with an
  /// exception after [stop].
  ({Future<void> done, void Function() stop}) listen(int id, File to, {void Function(int bytes)? onBytes}) {
    // There is one connection at a time over Bluetooth. Otherwise it has its own,
    // to be cut without touching anything else.
    final client = isSlow ? _client : _connect();
    var isOver = false;
    _isListening = true;
    final done = client.download(id, to, onBytes: onBytes).whenComplete(() {
      isOver = true;
      _isListening = false;
      if (!isSlow) client.close();
    });
    return (
      done: done,
      stop: () {
        if (isOver) return;
        isSlow ? cancel() : client.close();
      },
    );
  }

  /// The songs that can be taken off this device, since the other has them no
  /// worse. By our ids.
  Set<int> get removable => {
        for (final MapEntry(key: theirs, value: ours) in shared.entries)
          if (here.files[ours]! case final file)
            if (SongRemover.isCoveredBy(
              there.files[theirs]!,
              quickKey: file.quickKey,
              lossless: file.lossless,
              bitrate: file.bitrate,
            ))
              ours,
      };

  /// Takes songs off this device that the other one has. It is asked again
  /// first, and what it does not have right now stays.
  Future<SongsRemoved> remove(Set<int> ours) async {
    final theirs = {
      for (final MapEntry(:key, :value) in shared.entries)
        if (ours.contains(value)) key: value,
    };
    final sure = await _client.have(theirs.keys);
    final gone = await _service.remover.remove({for (final id in sure) theirs[id]!: there.files[id]!});
    return (songs: gone.songs, kept: ours.length - gone.songs, bytes: gone.bytes);
  }

  LibrarySnapshot _part(LibrarySnapshot all, Set<int> ids) => LibrarySnapshot(
        bundle: bundleFor(all.bundle, ids, personal: device.isMine),
        files: {
          for (final id in ids) id: ?all.files[id],
        },
      );

  /// Stops what is under way. The session can be used again.
  void cancel() {
    _client.close();
    _client = _connect();
  }

  /// Stops the transfer, and lets the other device say so.
  void stopTransfer() {
    _hasStopped = true;
    cancel();
  }

  /// To be said with the next question, which follows at once.
  var _hasStopped = false;

  var _isClosed = false;

  /// Ends the connection, and says so unless the other device did it.
  Future<void> close({bool quietly = false}) async {
    if (_isClosed) return;
    _isClosed = true;
    _client.close();
    if (!quietly && _way.intro.follows) {
      final client = _connect();
      try {
        await client.bye().timeout(Duration(seconds: isSlow ? 15 : 3));
      } on Exception {
        // It finds out by itself.
      } finally {
        client.close();
      }
    }
    _service._closed(this);
  }
}
