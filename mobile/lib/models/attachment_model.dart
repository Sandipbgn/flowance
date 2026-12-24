/// A bill/image attached to an expense or income. The bytes are a file in <app support>/attachments; this is the row.
class Attachment {
  final String id, ownerType, ownerId;

  /// File name inside the attachments directory ('' = not on this device yet).
  final String localPath;
  final String mime, sha256;
  final int size;

  /// pending (upload queued) | uploaded | failed
  final String uploadState;
  final bool downloaded;
  final DateTime createdAt;

  const Attachment({
    required this.id,
    this.ownerType = '',
    this.ownerId = '',
    this.localPath = '',
    required this.mime,
    required this.size,
    required this.sha256,
    this.uploadState = 'pending',
    this.downloaded = true,
    required this.createdAt,
  });

  bool get isPending => uploadState == 'pending';
  bool get isFailed => uploadState == 'failed';

  factory Attachment.fromRow(Map<String, Object?> r) => Attachment(
        id: r['id'] as String,
        ownerType: r['ownerType'] as String,
        ownerId: r['ownerId'] as String,
        localPath: (r['localPath'] as String?) ?? '',
        mime: r['mime'] as String,
        size: (r['size'] as num).toInt(),
        sha256: r['sha256'] as String,
        uploadState: r['uploadState'] as String,
        downloaded: r['downloaded'] == 1,
        createdAt: DateTime.tryParse('${r['createdAt']}') ?? DateTime.now(),
      );

  Map<String, Object?> toRow() => {
        'id': id,
        'ownerType': ownerType,
        'ownerId': ownerId,
        'localPath': localPath,
        'mime': mime,
        'size': size,
        'sha256': sha256,
        'uploadState': uploadState,
        'downloaded': downloaded ? 1 : 0,
        'createdAt': createdAt.toIso8601String(),
      };

  Attachment withOwner(String type, String id) => Attachment(
      id: this.id, ownerType: type, ownerId: id, localPath: localPath, mime: mime, size: size, sha256: sha256,
      uploadState: uploadState, downloaded: downloaded, createdAt: createdAt);
}
