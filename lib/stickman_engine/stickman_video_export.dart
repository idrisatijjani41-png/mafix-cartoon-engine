/// MP4 export adapter contract. Android frame encoding and audio muxing are
/// intentionally not implemented in this isolated prototype.
class StickmanVideoExport {
  const StickmanVideoExport();
  Future<String> exportMp4() => Future.error(UnsupportedError(
    'MP4 export bai fara aiki ba tukuna. Ana bukatar Android MediaCodec/MediaMuxer implementation.'));
}
