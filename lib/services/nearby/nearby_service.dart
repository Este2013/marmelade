import 'dart:async';
import 'dart:io';
import 'dart:typed_data' show Uint8List;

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
import '../../data/nearby/song_file.dart';
import '../../data/nearby/song_remover.dart';
import '../../data/repositories/settings_repository.dart';
import 'device_certificate.dart';
import 'nearby_client.dart';
import 'nearby_device.dart';
import 'nearby_discovery.dart';
import 'nearby_protocol.dart';
import 'nearby_server.dart';

/// Songs another device is sending here.
class NearbyArrival {
  const NearbyArrival({required this.device, required this.songs, this.result, this.ended = false});

  final PairedDevice device;
  final IncomingSongs songs;
  final IncomingResult? result;
  final bool ended;
}

class NearbyState {
  const NearbyState({
    this.isReady = false,
    this.name = '',
    this.found = const [],
    this.paired = const [],
    this.addresses = const [],
    this.folder,
    this.request,
    this.arrival,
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

  /// Somebody asking to be paired.
  final PairingRequest? request;
  final NearbyArrival? arrival;

  NearbyState copyWith({
    bool? isReady,
    String? name,
    List<FoundDevice>? found,
    List<PairedDevice>? paired,
    List<String>? addresses,
    LibraryFolder? Function()? folder,
    PairingRequest? Function()? request,
    NearbyArrival? Function()? arrival,
  }) =>
      NearbyState(
        isReady: isReady ?? this.isReady,
        name: name ?? this.name,
        found: found ?? this.found,
        paired: paired ?? this.paired,
        addresses: addresses ?? this.addresses,
        folder: folder == null ? this.folder : folder(),
        request: request == null ? this.request : request(),
        arrival: arrival == null ? this.arrival : arrival(),
      );
}

final nearbyProvider = NotifierProvider<NearbyService, NearbyState>(NearbyService.new);

/// Where songs are put together before they go in the library.
final nearbyStagingProvider = FutureProvider<Directory>(
  (ref) async => Directory(p.join((await StoragePaths.appSupport()).path, 'nearby')),
);

/// The nearby devices, for the app: listens and looks around while the page for
/// it is open, and keeps the devices that were paired.
class NearbyService extends Notifier<NearbyState> implements NearbyHost {
  DeviceCertificate? _certificate;
  String _id = '';
  NearbyServer? _server;
  NearbyDiscovery? _discovery;
  Timer? _arrivalTick;
  var _isOpen = false;

  SettingsRepository get _settings => ref.read(settingsRepositoryProvider);

  @override
  NearbyState build() {
    ref.onDispose(() => unawaited(_stop()));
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
    if (!_isOpen || !ref.mounted) return;
    state = state.copyWith(name: name, paired: paired, folder: () => folder);

    final server = _server ??= NearbyServer(host: this, certificate: certificate);
    await server.start();
    if (!_isOpen) return _stop();
    final addresses = await NearbyDiscovery.addresses();
    if (!_isOpen || !ref.mounted) return;
    await _alert(true);
    _discovery = NearbyDiscovery(
      me: intro,
      port: server.port,
      onChange: (found) {
        if (ref.mounted) state = state.copyWith(found: found);
      },
    );
    unawaited(_discovery!.start());
    state = state.copyWith(
      isReady: true,
      addresses: [
        for (final address in addresses)
          server.port == NearbyProtocol.port ? address.address : '${address.address}:${server.port}',
      ],
    );
  }

  /// The page was closed. Songs that are arriving still do.
  Future<void> close() async {
    _isOpen = false;
    _discovery?.stop();
    _discovery = null;
    if (!ref.mounted) return;
    state.request?.decline();
    if (state.arrival case final arrival? when !arrival.ended) return;
    await _stop();
  }

  Future<void> _stop() async {
    _arrivalTick?.cancel();
    _discovery?.stop();
    _discovery = null;
    final server = _server;
    _server = null;
    if (server == null) return;
    await _alert(false);
    await server.stop();
    // The page may be open again by now.
    if (ref.mounted && _server == null) {
      state = state.copyWith(isReady: false, found: const [], arrival: () => null, request: () => null);
    }
  }

  /// For the app closing: what came so far is added first.
  Future<void> shutdown() {
    _isOpen = false;
    return _stop();
  }

  /// A phone that dozes off drops the connection.
  static Future<void> _alert(bool on) async {
    await keepScreenOn(on);
    await hearNearbyDevices(on);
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
    final port = uri.hasPort ? uri.port : NearbyProtocol.port;
    final client = NearbyClient.stranger(host: uri.host, port: port, me: intro);
    try {
      return FoundDevice(await client.hello(), uri.host, port, DateTime.now());
    } finally {
      client.close();
    }
  }

  Future<PairedDevice> pair(
    FoundDevice device,
    Future<({bool isMine})?> Function(DeviceIntro them, String code) onCode,
  ) async {
    final client = NearbyClient.stranger(host: device.host, port: device.port, me: intro);
    try {
      final paired = await client.pair(onCode);
      await remember(paired);
      return paired;
    } finally {
      client.close();
    }
  }

  /// Reads both libraries and compares them.
  Future<NearbySession> connect(PairedDevice device) async {
    final found = foundAs(device);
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
    final session = NearbySession._(this, known, host, port);
    try {
      await session.compare();
    } catch (_) {
      session.close();
      rethrow;
    }
    await remember(known);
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
  Future<IncomingSongs> receive(LibrarySnapshot from, PairedDevice device) async {
    if (from.files.isNotEmpty && state.folder == null) throw const NearbyException(NearbyProblem.noFolder);
    final songs = await prepare(from, device);
    state = state.copyWith(arrival: () => NearbyArrival(device: device, songs: songs));
    _arrivalTick?.cancel();
    _arrivalTick = Timer.periodic(const Duration(milliseconds: 500), (_) {
      if (state.arrival case final arrival?) {
        state = state.copyWith(arrival: () => NearbyArrival(device: arrival.device, songs: arrival.songs));
      }
    });
    return songs;
  }

  SongRemover get remover => SongRemover(db: ref.read(databaseProvider), delete: deleteMusicFiles);

  Future<IncomingSongs> prepare(LibrarySnapshot from, PairedDevice device, {bool takesOver = false}) async => IncomingSongs(
        db: ref.read(databaseProvider),
        importer: ref.read(libraryImporterProvider),
        from: from,
        isMine: device.isMine,
        folder: state.folder,
        staging: await ref.read(nearbyStagingProvider.future),
        pairs: LibraryComparison.of(await snapshot(), from).pairs,
        takesOver: takesOver,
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
    if (!_isOpen) Timer(const Duration(seconds: 5), () => _isOpen ? null : unawaited(_stop()));
  }

  void dismissArrival() => state = state.copyWith(arrival: () => null);

  @override
  void asked(PairingRequest request) {
    if (!ref.mounted) return request.decline();
    state = state.copyWith(request: () => request);
    unawaited(request.closed.then((_) {
      if (ref.mounted && identical(state.request, request)) state = state.copyWith(request: () => null);
    }));
  }
}

/// A connection to a paired device, from the side that opened it.
class NearbySession {
  NearbySession._(this._service, this.device, this._host, this._port) {
    _client = _connect();
  }

  final NearbyService _service;
  final PairedDevice device;
  final String _host;
  final int _port;
  late NearbyClient _client;

  late LibrarySnapshot here;
  late LibrarySnapshot there;
  late LibraryComparison comparison;

  NearbyClient _connect() => NearbyClient.paired(device, host: _host, port: _port, me: _service.intro);

  Future<void> compare() async {
    there = await _client.library();
    here = await _service.snapshot();
    comparison = LibraryComparison.of(here, there);
    inCommon = device.isMine ? const [] : SharedCatalog.of(here.bundle, there.bundle);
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

  Future<IncomingResult> send(Set<int> ours, {void Function(NearbyProgress)? onProgress}) =>
      _client.send(_part(here, ours), artwork: _service.artwork, onProgress: onProgress);

  /// Has each device learn what the other knows about the songs on both.
  Future<IncomingResult> share() async {
    final both = shared;
    LibrarySnapshot about(LibrarySnapshot all, Iterable<int> ids) =>
        LibrarySnapshot(bundle: bundleFor(all.bundle, ids.toSet(), personal: device.isMine), files: const {});
    final here = await _client.fetch(await _service.prepare(about(there, both.keys), device));
    final there_ = await _client.send(about(this.here, both.values), artwork: _service.artwork);
    return IncomingResult(
      updated: here.updated + there_.updated,
      albums: here.albums + there_.albums,
      artists: here.artists + there_.artists,
    );
  }

  /// The artists and albums both have, where the other device says more or
  /// something else.
  late List<SharedEntry> inCommon;

  /// Takes what was picked of [inCommon]. The other device is not changed.
  Future<IncomingResult> take(Map<SharedEntry, Set<SharedField>> picked) async {
    final from = LibrarySnapshot(bundle: SharedCatalog.taking(here.bundle, there.bundle, picked), files: const {});
    await _client.fetch(await _service.prepare(from, device, takesOver: true));
    int count(bool albums) => picked.entries.where((e) => e.key.isAlbum == albums && e.value.isNotEmpty).length;
    return IncomingResult(albums: count(true), artists: count(false));
  }

  Future<Uint8List?> theirPicture(String sha) => _client.picture(sha);
  Future<File?> ourPicture(String sha) => _service.artwork(sha);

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

  void close() => _client.close();
}
