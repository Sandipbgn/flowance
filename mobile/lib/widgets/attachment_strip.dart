import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:image_picker/image_picker.dart';
import '../core/constants/app_theme.dart';
import '../core/local/local_attachment_repository.dart';
import '../core/repositories/attachment_files.dart';
import '../models/attachment_model.dart';
import '../screens/attachments/attachment_viewer.dart';
import 'sync_chip.dart' show engineOf;

enum PhotoSource { camera, gallery }

/// Returns the picked image bytes, or null when the user cancelled. Tests inject their own.
typedef PhotoPicker = Future<Uint8List?> Function(PhotoSource source);

/// Resized to 1600 px / JPEG 80 by the plugin (re-encoding), then metadata-stripped again in [sanitizeImage].
Future<Uint8List?> defaultPhotoPicker(PhotoSource source) async {
  final x = await ImagePicker().pickImage(
    source: source == PhotoSource.camera ? ImageSource.camera : ImageSource.gallery,
    maxWidth: 1600,
    maxHeight: 1600,
    imageQuality: 80,
  );
  return x?.readAsBytes();
}

/// Draft state of the photos of ONE transaction form. Nothing is written to the database until [commit]; files of
/// unsaved drafts are deleted by [discard] (and by the sweep if the app dies first).
class AttachmentController extends ChangeNotifier {
  final LocalAttachmentRepository repository;
  AttachmentController({LocalAttachmentRepository? repository}) : repository = repository ?? LocalAttachmentRepository();

  List<Attachment> _existing = [];
  final Set<String> _removed = {};
  final List<Attachment> _drafts = [];

  /// What the user currently sees: saved photos not marked for removal, then new drafts.
  List<Attachment> get items => [..._existing.where((a) => !_removed.contains(a.id)), ..._drafts];

  /// Photos added in this form and not saved yet.
  List<Attachment> get drafts => List.unmodifiable(_drafts);
  bool get dirty => _drafts.isNotEmpty || _removed.isNotEmpty;
  bool get canAdd => items.length < maxAttachmentsPerTransaction;

  /// Edit mode: shows the photos already saved for this transaction.
  Future<void> load(String ownerType, String ownerId) async {
    _existing = await repository.forOwner(ownerType, ownerId);
    notifyListeners();
  }

  /// Throws [AttachmentException] (unsupported format, too large, limit reached).
  Future<void> addBytes(Uint8List bytes) async {
    if (!canAdd) throw AttachmentException('You can attach up to $maxAttachmentsPerTransaction photos.');
    _drafts.add(await repository.saveDraft(bytes));
    notifyListeners();
  }

  Future<void> remove(Attachment a) async {
    if (_drafts.remove(a)) {
      await repository.discardDrafts([a]);
    } else {
      _removed.add(a.id);
    }
    notifyListeners();
  }

  /// Call after the transaction itself is saved: stores the drafts, queues their upload, applies removals.
  Future<void> commit(String ownerType, String ownerId) async {
    await repository.commit(ownerType, ownerId, add: _drafts, removeIds: _removed.toList());
    _drafts.clear();
    _removed.clear();
    await load(ownerType, ownerId);
  }

  /// The form was closed without saving: delete the files of the drafts.
  Future<void> discard() async {
    await repository.discardDrafts(_drafts);
    _drafts.clear();
    _removed.clear();
    notifyListeners();
  }
}

/// Horizontal thumbnails + "Add photo" for expense/income forms. Max 5. See docs/decisions/phase4-attachments.md.
class AttachmentField extends StatelessWidget {
  final AttachmentController controller;
  final PhotoPicker picker;
  const AttachmentField({super.key, required this.controller, this.picker = defaultPhotoPicker});

  Future<void> _add(BuildContext context) async {
    final source = await showModalBottomSheet<PhotoSource>(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(key: const ValueKey('pick_camera'), leading: const Icon(Icons.photo_camera_outlined), title: const Text('Take photo'), onTap: () => Navigator.pop(c, PhotoSource.camera)),
          ListTile(key: const ValueKey('pick_gallery'), leading: const Icon(Icons.photo_library_outlined), title: const Text('Choose from gallery'), onTap: () => Navigator.pop(c, PhotoSource.gallery)),
        ]),
      ),
    );
    if (source == null || !context.mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    try {
      final bytes = await picker(source);
      if (bytes != null) await controller.addBytes(bytes);
    } on AttachmentException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    } on PlatformException {
      messenger.showSnackBar(SnackBar(
          content: Text(source == PhotoSource.camera
              ? "The camera isn't available. Choose from gallery instead."
              : "Couldn't open your gallery. Check the app's photo access in Settings.")));
    } catch (_) {
      messenger.showSnackBar(const SnackBar(content: Text("Couldn't add this photo. Try another one.")));
    }
  }

  Future<void> _confirmRemove(BuildContext context, Attachment a) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Remove this photo?'),
        content: const Text('It will be removed when you save.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Keep')),
          TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('Remove')),
        ],
      ),
    );
    if (ok == true) await controller.remove(a);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final items = controller.items;
        final engine = engineOf(context);
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Photos', style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: 8),
          SizedBox(
            height: 84,
            child: ListView(scrollDirection: Axis.horizontal, children: [
              for (var i = 0; i < items.length; i++)
                Padding(
                  padding: const EdgeInsets.only(right: 10),
                  child: AttachmentThumb(
                    key: ValueKey('thumb_${items[i].id}'),
                    attachment: items[i],
                    repository: controller.repository,
                    onTap: () => AttachmentViewer.open(context, items,
                        index: i, repository: controller.repository, onDelete: (a) async { await controller.remove(a); return true; }),
                    onRemove: () => _confirmRemove(context, items[i]),
                    onRetry: () async {
                      await controller.repository.retryUpload(items[i].id);
                      await engine?.syncNow();
                    },
                  ),
                ),
              if (controller.canAdd)
                InkWell(
                  key: const ValueKey('attachment_add'),
                  borderRadius: BorderRadius.circular(14),
                  onTap: () => _add(context),
                  child: Container(
                    width: items.isEmpty ? 150 : 84,
                    decoration: BoxDecoration(border: Border.all(color: AppTheme.rule(context)), borderRadius: BorderRadius.circular(14)),
                    alignment: Alignment.center,
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      const Icon(Icons.add_a_photo_outlined, color: AppTheme.primaryColor),
                      const SizedBox(height: 4),
                      Text(items.isEmpty ? '+ Add photo' : 'Add', style: Theme.of(context).textTheme.labelMedium),
                    ]),
                  ),
                ),
            ]),
          ),
          if (items.isEmpty)
            Padding(padding: const EdgeInsets.only(top: 6), child: Text('Bills, receipts or anything you want to remember (up to $maxAttachmentsPerTransaction).', style: Theme.of(context).textTheme.bodySmall?.copyWith(color: AppTheme.sub(context)))),
        ]);
      },
    );
  }
}

/// One square thumbnail with the state badge (waiting / failed) and an optional remove button.
class AttachmentThumb extends StatefulWidget {
  final Attachment attachment;
  final LocalAttachmentRepository repository;
  final VoidCallback? onTap, onRemove;
  final Future<void> Function()? onRetry;
  final double size;
  const AttachmentThumb({super.key, required this.attachment, required this.repository, this.onTap, this.onRemove, this.onRetry, this.size = 84});

  @override
  State<AttachmentThumb> createState() => _AttachmentThumbState();
}

class _AttachmentThumbState extends State<AttachmentThumb> {
  late Future<File?> _file = widget.repository.fileOf(widget.attachment);

  @override
  void didUpdateWidget(AttachmentThumb old) {
    super.didUpdateWidget(old);
    if (old.attachment.id != widget.attachment.id || old.attachment.localPath != widget.attachment.localPath) {
      _file = widget.repository.fileOf(widget.attachment);
    }
  }

  @override
  Widget build(BuildContext context) {
    final a = widget.attachment;
    final s = widget.size;
    return Semantics(
      button: true,
      label: 'Photo attached. Tap to view.',
      child: SizedBox(
        width: s,
        height: s,
        child: Stack(children: [
          Positioned.fill(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: InkWell(
                onTap: widget.onTap,
                child: FutureBuilder<File?>(
                  future: _file,
                  builder: (context, snap) {
                    final f = snap.data;
                    if (f != null) return Image.file(f, fit: BoxFit.cover, cacheWidth: (s * 3).round(), errorBuilder: (_, __, ___) => _placeholder(context, Icons.broken_image_outlined));
                    return _placeholder(context, snap.connectionState == ConnectionState.done ? Icons.cloud_download_outlined : Icons.image_outlined);
                  },
                ),
              ),
            ),
          ),
          if (a.isFailed)
            Positioned(
              left: 4,
              bottom: 4,
              child: GestureDetector(
                key: const ValueKey('thumb_retry'),
                onTap: widget.onRetry,
                child: _badge(context, Icons.error_outline, 'Retry', AppTheme.errorColor),
              ),
            )
          else if (a.isPending && a.ownerId.isNotEmpty && a.downloaded)
            Positioned(left: 4, bottom: 4, child: _badge(context, Icons.cloud_upload_outlined, 'Waiting', AppTheme.warningColor)),
          if (widget.onRemove != null)
            Positioned(
              right: 0,
              top: 0,
              child: GestureDetector(
                key: const ValueKey('thumb_remove'),
                onTap: widget.onRemove,
                child: Semantics(
                  button: true,
                  label: 'Remove photo',
                  child: Container(
                    margin: const EdgeInsets.all(2),
                    padding: const EdgeInsets.all(2),
                    decoration: const BoxDecoration(color: Colors.black54, shape: BoxShape.circle),
                    child: const Icon(Icons.close, size: 16, color: Colors.white),
                  ),
                ),
              ),
            ),
        ]),
      ),
    );
  }

  Widget _placeholder(BuildContext context, IconData icon) =>
      Container(color: AppTheme.track(context), alignment: Alignment.center, child: Icon(icon, color: AppTheme.sub(context)));

  Widget _badge(BuildContext context, IconData icon, String text, Color color) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
        decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(8)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 12, color: Colors.white),
          const SizedBox(width: 2),
          Text(text, style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w600)),
        ]),
      );
}

/// Read-only strip for detail screens: tap a thumbnail to open the viewer (no remove buttons).
class AttachmentStrip extends StatefulWidget {
  final String ownerType, ownerId;
  final LocalAttachmentRepository? repository;
  const AttachmentStrip({super.key, required this.ownerType, required this.ownerId, this.repository});

  @override
  State<AttachmentStrip> createState() => _AttachmentStripState();
}

class _AttachmentStripState extends State<AttachmentStrip> {
  late final LocalAttachmentRepository _repo = widget.repository ?? LocalAttachmentRepository();
  List<Attachment> _items = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final l = await _repo.forOwner(widget.ownerType, widget.ownerId);
    if (mounted) setState(() => _items = l);
  }

  @override
  Widget build(BuildContext context) {
    if (_items.isEmpty) return const SizedBox.shrink();
    return SizedBox(
      height: 84,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: _items.length,
        separatorBuilder: (_, __) => const SizedBox(width: 10),
        itemBuilder: (_, i) => AttachmentThumb(
          attachment: _items[i],
          repository: _repo,
          onTap: () => AttachmentViewer.open(context, _items, index: i, repository: _repo).then((_) => _load()),
        ),
      ),
    );
  }
}
