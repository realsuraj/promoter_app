import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:intl/intl.dart';

import '../../../core/network/api_client.dart';
import '../../sales/domain/promoter_models.dart';

Future<void> showPromoterPhoto(
  BuildContext context,
  String url,
  String title,
) => Navigator.of(context).push<void>(
  MaterialPageRoute(
    builder:
        (_) => Scaffold(
          appBar: AppBar(title: Text(title)),
          body: SafeArea(
            child: Center(
              child: InteractiveViewer(
                maxScale: 5,
                child: _PhotoImage(url: url),
              ),
            ),
          ),
        ),
  ),
);

class PromoterPhotoGallery extends StatefulWidget {
  const PromoterPhotoGallery({super.key});

  @override
  State<PromoterPhotoGallery> createState() => _PromoterPhotoGalleryState();
}

class _PromoterPhotoGalleryState extends State<PromoterPhotoGallery> {
  final _photos = <PromoterPhoto>[];
  String? _next;
  bool _loading = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool more = false}) async {
    if (_loading) return;
    final api = context.read<ApiClient>();
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final page = await api.getMyPhotos(before: more ? _next : null);
      if (!mounted) return;
      setState(() {
        if (!more) _photos.clear();
        _photos.addAll(page.items);
        _next = page.nextBefore;
      });
    } catch (_) {
      if (mounted)
        setState(() => _error = 'Could not load your photos. Try again.');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('My photos')),
    body: RefreshIndicator(
      onRefresh: _load,
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          if (_photos.isEmpty && !_loading && _error == null)
            const SliverFillRemaining(
              hasScrollBody: false,
              child: Center(child: Text('No photos uploaded yet.')),
            ),
          SliverPadding(
            padding: const EdgeInsets.all(12),
            sliver: SliverGrid.builder(
              gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: 230,
                mainAxisSpacing: 12,
                crossAxisSpacing: 12,
              ),
              itemCount: _photos.length,
              itemBuilder: (context, index) {
                final photo = _photos[index];
                return Card(
                  key: ValueKey(photo.id),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap:
                        () =>
                            showPromoterPhoto(context, photo.url, photo.label),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(
                          child: _PhotoImage(url: photo.url, thumbnail: true),
                        ),
                        Padding(
                          padding: const EdgeInsets.all(8),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                photo.label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              Text(
                                DateFormat.yMMMd().add_jm().format(
                                  photo.uploadedAt.toLocal(),
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Center(
                child:
                    _loading
                        ? const CircularProgressIndicator()
                        : _error != null
                        ? Column(
                          children: [
                            Text(_error!),
                            TextButton(
                              onPressed: _load,
                              child: const Text('Retry'),
                            ),
                          ],
                        )
                        : _next != null
                        ? OutlinedButton(
                          onPressed: () => _load(more: true),
                          child: const Text('Load more'),
                        )
                        : const SizedBox.shrink(),
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

class _PhotoImage extends StatefulWidget {
  const _PhotoImage({required this.url, this.thumbnail = false});
  final String url;
  final bool thumbnail;

  @override
  State<_PhotoImage> createState() => _PhotoImageState();
}

class _PhotoImageState extends State<_PhotoImage> {
  late Future<Uint8List> _image;

  @override
  void initState() {
    super.initState();
    _image = _fetch();
  }

  Future<Uint8List> _fetch() => context.read<ApiClient>().promoterPhoto(
    widget.url,
    thumbnail: widget.thumbnail,
  );

  @override
  Widget build(BuildContext context) => FutureBuilder<Uint8List>(
    future: _image,
    builder: (context, snapshot) {
      if (snapshot.connectionState != ConnectionState.done)
        return const Center(child: CircularProgressIndicator());
      if (snapshot.hasError) return _unavailable();
      return Image.memory(
        snapshot.data!,
        fit: widget.thumbnail ? BoxFit.cover : BoxFit.contain,
        errorBuilder: (_, _, _) => _unavailable(),
      );
    },
  );

  Widget _unavailable() => Center(
    child:
        widget.thumbnail
            ? const Icon(
              Icons.broken_image_outlined,
              semanticLabel: 'Preview unavailable',
            )
            : TextButton(
              onPressed: () => setState(() => _image = _fetch()),
              child: const Text('Photo unavailable. Retry'),
            ),
  );
}
