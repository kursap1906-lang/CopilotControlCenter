import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import 'community_video_embed_io.dart'
    if (dart.library.js_interop) 'community_video_embed_web.dart'
    as embed;

/// A hosted player (YouTube/Vimeo) recognised from a pasted page link.
class CommunityHostedVideo {
  const CommunityHostedVideo({
    required this.provider,
    required this.embedUrl,
    this.thumbnailUrl,
  });

  final String provider;
  final String embedUrl;
  final String? thumbnailUrl;

  static CommunityHostedVideo? parse(String? url) {
    final uri = url == null ? null : Uri.tryParse(url);
    if (uri == null || !uri.hasScheme) return null;
    final host = uri.host.toLowerCase().replaceFirst(RegExp(r'^(www|m)\.'), '');
    String? youtubeId;
    if (host == 'youtu.be' && uri.pathSegments.isNotEmpty) {
      youtubeId = uri.pathSegments.first;
    } else if (host == 'youtube.com' || host == 'youtube-nocookie.com') {
      final segments = uri.pathSegments;
      if (segments.length >= 2 &&
          const {'embed', 'shorts', 'live'}.contains(segments.first)) {
        youtubeId = segments[1];
      } else {
        youtubeId = uri.queryParameters['v'];
      }
    }
    if (youtubeId != null && RegExp(r'^[\w-]{6,20}$').hasMatch(youtubeId)) {
      return CommunityHostedVideo(
        provider: 'YouTube',
        embedUrl:
            'https://www.youtube-nocookie.com/embed/$youtubeId?autoplay=1&rel=0',
        thumbnailUrl: 'https://img.youtube.com/vi/$youtubeId/hqdefault.jpg',
      );
    }
    if (host == 'vimeo.com' || host == 'player.vimeo.com') {
      final id = uri.pathSegments.lastWhere(
        (segment) => RegExp(r'^\d+$').hasMatch(segment),
        orElse: () => '',
      );
      if (id.isNotEmpty) {
        return CommunityHostedVideo(
          provider: 'Vimeo',
          embedUrl: 'https://player.vimeo.com/video/$id?autoplay=1',
        );
      }
    }
    return null;
  }
}

typedef CommunityVideoControllerFactory = VideoPlayerController Function(
  Uri source,
);

/// Inline video player for Community presentations. Uploaded files and direct
/// MP4/WebM links play with built-in controls; YouTube/Vimeo links use the
/// provider's embedded player on the web. Nothing is loaded until Play.
class CommunityVideoPlayer extends StatefulWidget {
  const CommunityVideoPlayer({
    required this.source,
    required this.label,
    this.allowEmbed = true,
    this.onOpenExternal,
    this.controllerFactory,
    this.embedBuilder,
    super.key,
  });

  final String source;
  final String label;

  /// Iframes swallow pointer events, so the editor shows hosted videos as a
  /// poster only and plays them once published.
  final bool allowEmbed;
  final ValueChanged<String>? onOpenExternal;
  final CommunityVideoControllerFactory? controllerFactory;
  @visibleForTesting
  final Widget? Function(String embedUrl)? embedBuilder;

  @override
  State<CommunityVideoPlayer> createState() => _CommunityVideoPlayerState();
}

class _CommunityVideoPlayerState extends State<CommunityVideoPlayer> {
  VideoPlayerController? _controller;
  bool _loading = false;
  bool _embedActive = false;
  String? _error;

  CommunityHostedVideo? get _hosted =>
      CommunityHostedVideo.parse(widget.source);

  @override
  void didUpdateWidget(CommunityVideoPlayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.source != widget.source) _reset();
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  void _reset() {
    _controller?.dispose();
    _controller = null;
    _loading = false;
    _embedActive = false;
    _error = null;
  }

  Future<void> _play() async {
    final hosted = _hosted;
    if (hosted != null) {
      if (!widget.allowEmbed) return;
      final embedded = (widget.embedBuilder ?? embed.communityVideoEmbed)(
        hosted.embedUrl,
      );
      if (embedded != null) {
        setState(() => _embedActive = true);
      } else {
        widget.onOpenExternal?.call(widget.source);
      }
      return;
    }
    final uri = Uri.tryParse(widget.source);
    if (uri == null) {
      setState(() => _error = 'Nieprawidłowy adres wideo.');
      return;
    }
    final controller =
        (widget.controllerFactory ?? VideoPlayerController.networkUrl)(uri);
    setState(() {
      _controller = controller;
      _loading = true;
      _error = null;
    });
    try {
      await controller.initialize();
      await controller.play();
      if (!mounted) return;
      setState(() => _loading = false);
    } on Object {
      await controller.dispose();
      if (!mounted) return;
      setState(() {
        _controller = null;
        _loading = false;
        _error = 'Nie udało się odtworzyć wideo.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final hosted = _hosted;
    if (_embedActive && hosted != null) {
      return KeyedSubtree(
        key: const ValueKey('community-video-embed'),
        child:
            (widget.embedBuilder ?? embed.communityVideoEmbed)(
              hosted.embedUrl,
            ) ??
            const SizedBox.shrink(),
      );
    }
    final controller = _controller;
    if (controller != null && !_loading) {
      return _ControlledVideo(
        controller: controller,
        onFullscreen: () => _openFullscreen(controller),
      );
    }
    return _Poster(
      label: widget.label,
      thumbnailUrl: hosted?.thumbnailUrl,
      provider: hosted?.provider,
      hint: hosted != null && !widget.allowEmbed
          ? 'Film ${hosted.provider} odtworzysz po publikacji'
          : null,
      loading: _loading,
      error: _error,
      onPlay: _loading ? null : _play,
      onOpenExternal: widget.onOpenExternal == null
          ? null
          : () => widget.onOpenExternal!(widget.source),
    );
  }

  Future<void> _openFullscreen(VideoPlayerController controller) =>
      showDialog<void>(
        context: context,
        barrierColor: Colors.black,
        builder: (context) => Dialog.fullscreen(
          backgroundColor: Colors.black,
          child: Stack(
            children: [
              Center(
                child: _ControlledVideo(controller: controller, contain: true),
              ),
              Positioned(
                top: 12,
                right: 12,
                child: IconButton.filledTonal(
                  tooltip: 'Zamknij pełny ekran',
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.fullscreen_exit),
                ),
              ),
            ],
          ),
        ),
      );
}

class _ControlledVideo extends StatefulWidget {
  const _ControlledVideo({
    required this.controller,
    this.onFullscreen,
    this.contain = false,
  });

  final VideoPlayerController controller;
  final VoidCallback? onFullscreen;
  final bool contain;

  @override
  State<_ControlledVideo> createState() => _ControlledVideoState();
}

class _ControlledVideoState extends State<_ControlledVideo> {
  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_refresh);
  }

  @override
  void didUpdateWidget(_ControlledVideo oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_refresh);
      widget.controller.addListener(_refresh);
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_refresh);
    super.dispose();
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  static String _time(Duration value) {
    final minutes = value.inMinutes.remainder(60).toString().padLeft(2, '0');
    final seconds = value.inSeconds.remainder(60).toString().padLeft(2, '0');
    return value.inHours > 0
        ? '${value.inHours}:$minutes:$seconds'
        : '$minutes:$seconds';
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final value = controller.value;
    final size = value.size.isEmpty ? const Size(16, 9) : value.size;
    return ColoredBox(
      key: const ValueKey('community-video-player'),
      color: Colors.black,
      child: Stack(
        fit: StackFit.expand,
        children: [
          GestureDetector(
            onTap: () =>
                value.isPlaying ? controller.pause() : controller.play(),
            child: FittedBox(
              fit: widget.contain ? BoxFit.contain : BoxFit.cover,
              clipBehavior: Clip.hardEdge,
              child: SizedBox(
                width: size.width,
                height: size.height,
                child: VideoPlayer(controller),
              ),
            ),
          ),
          if (value.isBuffering)
            const Center(child: CircularProgressIndicator()),
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: Container(
              padding: const EdgeInsets.fromLTRB(4, 8, 8, 2),
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Color(0x00000000), Color(0xcc000000)],
                ),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  VideoProgressIndicator(
                    controller,
                    allowScrubbing: true,
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    colors: const VideoProgressColors(
                      playedColor: Color(0xff7b61ff),
                      bufferedColor: Color(0x66ffffff),
                      backgroundColor: Color(0x33ffffff),
                    ),
                  ),
                  Row(
                    children: [
                      IconButton(
                        key: const ValueKey('community-video-toggle'),
                        tooltip: value.isPlaying ? 'Pauza' : 'Odtwórz',
                        visualDensity: VisualDensity.compact,
                        color: Colors.white,
                        onPressed: () => value.isPlaying
                            ? controller.pause()
                            : controller.play(),
                        icon: Icon(
                          value.isPlaying ? Icons.pause : Icons.play_arrow,
                        ),
                      ),
                      IconButton(
                        tooltip: value.volume == 0 ? 'Włącz dźwięk' : 'Wycisz',
                        visualDensity: VisualDensity.compact,
                        color: Colors.white,
                        onPressed: () =>
                            controller.setVolume(value.volume == 0 ? 1 : 0),
                        icon: Icon(
                          value.volume == 0
                              ? Icons.volume_off
                              : Icons.volume_up,
                        ),
                      ),
                      Expanded(
                        child: Text(
                          '${_time(value.position)} / ${_time(value.duration)}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 11,
                            color: Colors.white,
                          ),
                        ),
                      ),
                      if (widget.onFullscreen != null)
                        IconButton(
                          tooltip: 'Pełny ekran',
                          visualDensity: VisualDensity.compact,
                          color: Colors.white,
                          onPressed: widget.onFullscreen,
                          icon: const Icon(Icons.fullscreen),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Poster extends StatelessWidget {
  const _Poster({
    required this.label,
    required this.loading,
    this.thumbnailUrl,
    this.provider,
    this.hint,
    this.error,
    this.onPlay,
    this.onOpenExternal,
  });

  final String label;
  final String? thumbnailUrl;
  final String? provider;
  final String? hint;
  final bool loading;
  final String? error;
  final VoidCallback? onPlay;
  final VoidCallback? onOpenExternal;

  @override
  Widget build(BuildContext context) => Material(
    color: const Color(0xff101826),
    child: InkWell(
      key: const ValueKey('community-video-play'),
      onTap: onPlay,
      child: Stack(
        fit: StackFit.expand,
        children: [
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: [Color(0xff2a1f4e), Color(0xff0f2a3a)],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
            ),
          ),
          if (thumbnailUrl != null)
            Image.network(
              thumbnailUrl!,
              fit: BoxFit.cover,
              errorBuilder: (context, error, stack) => const SizedBox.shrink(),
            ),
          if (thumbnailUrl != null) const ColoredBox(color: Color(0x55000000)),
          Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (loading)
                  const SizedBox.square(
                    dimension: 44,
                    child: CircularProgressIndicator(),
                  )
                else
                  const Icon(
                    Icons.play_circle_fill,
                    size: 52,
                    color: Color(0xffffffff),
                  ),
                const SizedBox(height: 6),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  child: Text(
                    error ?? label,
                    maxLines: 2,
                    textAlign: TextAlign.center,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      color: error == null ? null : const Color(0xffffb4b4),
                    ),
                  ),
                ),
                if (hint != null ||
                    (provider != null && !kIsWeb && onOpenExternal != null))
                  Text(
                    hint ?? 'Otworzy się w aplikacji $provider',
                    style: const TextStyle(
                      fontSize: 11,
                      color: Color(0xffb7c4dc),
                    ),
                  ),
                if (error != null && onOpenExternal != null)
                  TextButton.icon(
                    onPressed: onOpenExternal,
                    icon: const Icon(Icons.open_in_new, size: 16),
                    label: const Text('Otwórz w przeglądarce'),
                  ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}
