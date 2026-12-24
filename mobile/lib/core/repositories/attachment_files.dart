import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Max attachments per transaction and bytes per attachment (after compression); mirrors the server.
const maxAttachmentsPerTransaction = 5;
const maxAttachmentBytes = 5 * 1024 * 1024;

/// Tests point this at a temp directory.
@visibleForTesting
Future<Directory> Function()? attachmentDirOverride;

/// <application support>/attachments: app-private, never the gallery or shared storage.
Future<Directory> attachmentsDir() async {
  final d = attachmentDirOverride != null
      ? await attachmentDirOverride!()
      : Directory(p.join((await getApplicationSupportDirectory()).path, 'attachments'));
  await d.create(recursive: true);
  return d;
}

/// Logout / account deletion.
Future<void> deleteAttachmentFiles() async {
  final d = attachmentDirOverride != null ? await attachmentDirOverride!() : Directory(p.join((await getApplicationSupportDirectory()).path, 'attachments'));
  if (await d.exists()) await d.delete(recursive: true);
}

/// Thrown with a message that is safe to show to the user.
class AttachmentException implements Exception {
  final String message;
  AttachmentException(this.message);
  @override
  String toString() => message;
}

/// Removes everything that can identify where/when/with what a photo was taken, and returns the cleaned bytes with
/// their mime type. JPEG: drops APP1 (EXIF, XMP), APP3–APP13, APP15 and COM, keeps APP0 (JFIF), APP2 (ICC colour
/// profile) and APP14 (Adobe colour transform). PNG: drops the text/time/EXIF chunks (tEXt, zTXt, iTXt, eXIf, tIME).
/// Anything else is refused: the app only stores formats the server accepts and this code can clean.
({Uint8List bytes, String mime}) sanitizeImage(Uint8List b) {
  if (b.length > 3 && b[0] == 0xFF && b[1] == 0xD8 && b[2] == 0xFF) return (bytes: _stripJpeg(b), mime: 'image/jpeg');
  if (b.length > 8 && b[0] == 0x89 && b[1] == 0x50 && b[2] == 0x4E && b[3] == 0x47) return (bytes: _stripPng(b), mime: 'image/png');
  throw AttachmentException('Only JPEG or PNG photos can be attached.');
}

Uint8List _stripJpeg(Uint8List b) {
  final out = BytesBuilder(copy: false)..add(const [0xFF, 0xD8]);
  var i = 2;
  while (i + 4 <= b.length) {
    if (b[i] != 0xFF) throw AttachmentException('This photo looks damaged.');
    final m = b[i + 1];
    if (m == 0xFF) { i++; continue; } // fill byte
    if (m == 0xDA) { out.add(b.sublist(i)); return out.takeBytes(); } // start of scan: the rest is image data
    if (m == 0xD9) { out.add(const [0xFF, 0xD9]); return out.takeBytes(); }
    if (m == 0x01 || (m >= 0xD0 && m <= 0xD7)) { out.add(b.sublist(i, i + 2)); i += 2; continue; } // no length
    final len = (b[i + 2] << 8) | b[i + 3];
    if (len < 2 || i + 2 + len > b.length) throw AttachmentException('This photo looks damaged.');
    final keep = m == 0xE0 || m == 0xE2 || m == 0xEE || !(m == 0xE1 || (m >= 0xE3 && m <= 0xEF) || m == 0xFE);
    if (keep) out.add(b.sublist(i, i + 2 + len));
    i += 2 + len;
  }
  throw AttachmentException('This photo looks damaged.');
}

Uint8List _stripPng(Uint8List b) {
  const drop = {'tEXt', 'zTXt', 'iTXt', 'eXIf', 'tIME'};
  final out = BytesBuilder(copy: false)..add(b.sublist(0, 8));
  var i = 8;
  while (i + 12 <= b.length) {
    final len = (b[i] << 24) | (b[i + 1] << 16) | (b[i + 2] << 8) | b[i + 3];
    final end = i + 12 + len;
    if (len < 0 || end > b.length) throw AttachmentException('This photo looks damaged.');
    final type = String.fromCharCodes(b.sublist(i + 4, i + 8));
    if (!drop.contains(type)) out.add(b.sublist(i, end));
    i = end;
    if (type == 'IEND') return out.takeBytes();
  }
  throw AttachmentException('This photo looks damaged.');
}
