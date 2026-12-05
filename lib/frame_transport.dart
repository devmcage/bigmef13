// Fallback for hosts without a direct native adapter. The browser-first
// implementation uses FrameBridge and the bundled Node helper instead.
abstract interface class FrameTransport {
  Future<List<FramePhoto>> listPhotos();
  Future<void> upload(String filename, List<int> png);
  Future<void> delete(String id);
  Future<void> startSlideshow(
    List<String> ids,
    Duration interval,
    bool shuffle,
  );
  Future<void> stopSlideshow();
}

class FramePhoto {
  final String id, name;
  const FramePhoto(this.id, this.name);
}

class UnverifiedF13Transport implements FrameTransport {
  Never _unavailable() => throw UnsupportedError(
    'Direct native F13 transport is unavailable. Use the local browser helper. No command was sent.',
  );
  @override
  Future<List<FramePhoto>> listPhotos() async => _unavailable();
  @override
  Future<void> upload(String filename, List<int> png) async => _unavailable();
  @override
  Future<void> delete(String id) async => _unavailable();
  @override
  Future<void> startSlideshow(
    List<String> ids,
    Duration interval,
    bool shuffle,
  ) async => _unavailable();
  @override
  Future<void> stopSlideshow() async => _unavailable();
}
