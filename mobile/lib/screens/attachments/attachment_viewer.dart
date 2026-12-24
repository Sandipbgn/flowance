import 'dart:io';
import 'package:flutter/material.dart';
import '../../core/local/local_attachment_repository.dart';
import '../../core/repositories/attachment_files.dart' show AttachmentException;
import '../../core/sync/attachment_transport.dart';
import '../../models/attachment_model.dart';
import '../../widgets/sync_chip.dart' show engineOf;

/// Full-screen pager with pinch-zoom. Photos that are not on this phone yet are downloaded when their page opens
/// (spinner, then a retry button if it fails). [onDelete] adds a delete button; it returns true once the photo is gone.
class AttachmentViewer extends StatefulWidget {
  final List<Attachment> items;
  final int initialIndex;
  final Future<bool> Function(Attachment)? onDelete;
  final LocalAttachmentRepository? repository;
  final AttachmentTransport? blobs;
  const AttachmentViewer({super.key, required this.items, this.initialIndex = 0, this.onDelete, this.repository, this.blobs});

  static Future<void> open(BuildContext context, List<Attachment> items,
      {int index = 0, Future<bool> Function(Attachment)? onDelete, LocalAttachmentRepository? repository}) {
    return Navigator.of(context).push(MaterialPageRoute<void>(
      fullscreenDialog: true,
      builder: (_) => AttachmentViewer(items: items, initialIndex: index, onDelete: onDelete, repository: repository, blobs: engineOf(context)?.blobs),
    ));
  }

  @override
  State<AttachmentViewer> createState() => _AttachmentViewerState();
}

class _AttachmentViewerState extends State<AttachmentViewer> {
  late final List<Attachment> _items = [...widget.items];
  late final PageController _page = PageController(initialPage: widget.initialIndex.clamp(0, widget.items.isEmpty ? 0 : widget.items.length - 1));
  late final LocalAttachmentRepository _repo = widget.repository ?? LocalAttachmentRepository();
  late int _index = _page.initialPage;

  @override
  void dispose() {
    _page.dispose();
    super.dispose();
  }

  Future<void> _delete() async {
    final a = _items[_index];
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Remove this photo?'),
        content: const Text('It will be removed from this transaction.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Keep')),
          TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('Remove')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final deleted = await widget.onDelete!(a);
    if (!mounted || !deleted) return;
    if (_items.length == 1) {
      Navigator.of(context).pop();
      return;
    }
    setState(() {
      _items.removeAt(_index);
      _index = _index.clamp(0, _items.length - 1);
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        leading: IconButton(tooltip: 'Close', icon: const Icon(Icons.close), onPressed: () => Navigator.of(context).maybePop()),
        title: Text(_items.isEmpty ? 'Photos' : 'Photo ${_index + 1} of ${_items.length}'),
        actions: [
          if (widget.onDelete != null && _items.isNotEmpty)
            IconButton(key: const ValueKey('viewer_delete'), tooltip: 'Remove photo', icon: const Icon(Icons.delete_outline), onPressed: _delete),
        ],
      ),
      body: _items.isEmpty
          ? const Center(child: Text('No photos', style: TextStyle(color: Colors.white70)))
          : PageView.builder(
              controller: _page,
              itemCount: _items.length,
              onPageChanged: (i) => setState(() => _index = i),
              itemBuilder: (_, i) => _ViewerPage(key: ValueKey(_items[i].id), item: _items[i], repo: _repo, blobs: widget.blobs),
            ),
    );
  }
}

class _ViewerPage extends StatefulWidget {
  final Attachment item;
  final LocalAttachmentRepository repo;
  final AttachmentTransport? blobs;
  const _ViewerPage({super.key, required this.item, required this.repo, required this.blobs});

  @override
  State<_ViewerPage> createState() => _ViewerPageState();
}

class _ViewerPageState extends State<_ViewerPage> {
  late Future<File> _file = widget.repo.open(widget.item, widget.blobs);

  void _retry() => setState(() => _file = widget.repo.open(widget.item, widget.blobs));

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<File>(
      future: _file,
      builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator(key: ValueKey('viewer_loading'), color: Colors.white));
        }
        if (snap.hasError) {
          final msg = snap.error is AttachmentException ? '${snap.error}' : 'This photo could not be opened.';
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                const Icon(Icons.cloud_off_outlined, color: Colors.white70, size: 48),
                const SizedBox(height: 12),
                Text(msg, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white)),
                const SizedBox(height: 16),
                OutlinedButton(key: const ValueKey('viewer_retry'), onPressed: _retry, child: const Text('Try again')),
              ]),
            ),
          );
        }
        return InteractiveViewer(
          maxScale: 5,
          child: Center(
            child: Image.file(snap.data!, fit: BoxFit.contain, errorBuilder: (_, __, ___) => const Icon(Icons.broken_image_outlined, color: Colors.white70, size: 48)),
          ),
        );
      },
    );
  }
}
