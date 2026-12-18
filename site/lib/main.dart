// The On the Docket website's home page, drawn as a book.
//
// The home page (site/web/index.html) is the source of truth: its book's
// pages are HTML <section>s, which site/web/book-host.js checks and writes
// as JSON on `window.__bookPages` before this app starts. The app loads the
// site's own fonts, draws the pages with page_turn_animation, and talks to
// the page through a few `window.__book*` functions (page changes, turns,
// links).
//
// The pages are notebook paper drawn with hand_drawn_toolkit, as in the
// app's day pages; the app's red is kept for accents.
import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:hand_drawn_toolkit/hand_drawn_toolkit.dart';
import 'package:page_turn_animation/page_turn_animation.dart';

// ── The home page's interface ─────────────────────────────────────────────
// site/web/book-host.js sets all of these before it loads this app.

@JS('__bookPages')
external JSString get _pagesJson;

@JS('__bookReady')
external JSFunction get _ready;

@JS('__bookFailed')
external JSFunction get _failed;

@JS('__bookNavigate')
external JSFunction get _navigate;

@JS('__bookTurn')
external JSFunction get _turn;

/// Where the site keeps its fonts (the book host's `data-font-base`).
@JS('__bookFontBase')
external JSString get _fontBase;

/// Where the book sits in the drawing area, as `[left, top, width, height]`
/// in CSS pixels. The drawing area is larger than the book so that a page
/// lifted past the book's edges, and its shadow, are not cut off.
@JS('__bookFrame')
external JSFunction get _frameFn;

@JS('fetch')
external JSPromise<_Response> _fetch(JSString url);

extension type _Response._(JSObject _) implements JSObject {
  external bool get ok;
  external JSPromise<JSArrayBuffer> arrayBuffer();
}

/// Writes to the browser's console with [method] (`warn`, `error`).
void _console(String method, String message) =>
    (globalContext['console'] as JSObject).callMethod(
      method.toJS,
      message.toJS,
    );

/// The book's frame in the drawing area, or null while it has no size.
Rect? _readFrame() {
  final v = (_frameFn.callAsFunction() as JSArray<JSNumber>).toDart
      .map((n) => n.toDartDouble)
      .toList();
  if (v[2] <= 0 || v[3] <= 0) return null;
  return Rect.fromLTWH(v[0], v[1], v[2], v[3]);
}

// ── The look ──────────────────────────────────────────────────────────────

/// The app's colours (lib/core/constants/app_colors.dart in the app), with
/// darker shades of its taupe and red for small text, so that it meets WCAG
/// AA on the paper.
const _paper = Color(0xFFFFFDF7); // the app's cream cards
const _paperEdge = Color(0xFFD1C7B8); // the app's borders
const _rule = Color(0xFFE0D5C5); // the app's ruled lines
const _ink = Color(0xFF2B2320); // the app's warm ink
const _inkSoft = Color(0xFF78695C); // the app's taupe, darkened for text
const _accent = Color(0xFFC85C51); // the app's muted red
const _accentText = Color(0xFFAC4F45); // the red, darkened for text
const _check = Color(0xFF6A9E6A); // the app's "completed" sage

const _body = 'Mali';
const _display = 'Gaegu';

/// Body text size and the notebook's row height, on the sheet (see
/// [_sheetWidth]).
const _textSize = 15.0;
const _row = 26.0;

/// Every page is laid out on a sheet this wide (in logical pixels), shaped
/// like the page, and then scaled to the page's real size, like a printed
/// page. Each page holds the same words on every screen: smaller screens
/// show them smaller, and nothing is cut off.
const _sheetWidth = 420.0;

/// The most the sheet may grow so that the longest page fits. A larger
/// sheet holds more, and once scaled to the page its type is smaller; past
/// this the type would be too small, so a page that needs more is cut off
/// (and the browser's console says so).
const _maxFit = 1.6;

const _bold = TextStyle(fontWeight: FontWeight.w600);

// ── Start-up ──────────────────────────────────────────────────────────────

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final List<BookPage> pages;
  try {
    pages = _readPages();
    // Without its fonts the book would measure and draw in another font.
    await _loadFonts(_fontBase.toDart);
  } catch (e) {
    _console('error', 'On the Docket book: $e');
    _failed.callAsFunction();
    return;
  }
  runApp(BookApp(pages: pages));
}

/// Loads Mali and Gaegu from the site's own fonts folder, the same files its
/// stylesheet uses, so a visitor downloads each font once. All four are
/// downloaded together, and fail together if one of them can't be.
Future<void> _loadFonts(String base) async {
  Future<ByteData> get(String file) async {
    final response = await _fetch('$base$file'.toJS).toDart;
    if (!response.ok) throw StateError('$file was not found');
    final buffer = await response.arrayBuffer().toDart;
    return ByteData.view(buffer.toDart);
  }

  final [
    maliRegular,
    maliSemiBold,
    gaeguRegular,
    gaeguBold,
  ] = await Future.wait([
    get('Mali-Regular.ttf'),
    get('Mali-SemiBold.ttf'),
    get('Gaegu-Regular.ttf'),
    get('Gaegu-Bold.ttf'),
  ]);
  final body = FontLoader(_body)
    ..addFont(Future.value(maliRegular))
    ..addFont(Future.value(maliSemiBold));
  final display = FontLoader(_display)
    ..addFont(Future.value(gaeguRegular))
    ..addFont(Future.value(gaeguBold));
  await Future.wait([body.load(), display.load()]);
}

// ── The pages, as the home page wrote them ────────────────────────────────

// Each page arrives as a JSON object with the fields of its kind; a field
// that is missing or of the wrong type is an error.

/// A JSON object, as jsonDecode gives it.
typedef JsonMap = Map<String, Object?>;

List<Object?> _list(Object? json) => json as List<Object?>;

/// A run of text, bold or not.
class Run {
  const Run(this.text, {this.bold = false});

  Run.fromJson(JsonMap json)
    : text = json['t'] as String,
      bold = json['b'] as bool;

  final String text;
  final bool bold;
}

List<Run> _runs(Object? json) => [
  for (final r in _list(json)) Run.fromJson(r as JsonMap),
];

/// A link: its label, and where it goes.
typedef Link = ({String label, String href});

Link _link(Object? json) {
  final j = json as JsonMap;
  return (label: j['label'] as String, href: j['href'] as String);
}

/// A question, its answer, and the links shown under the answer.
typedef Question = ({String question, List<Run> answer, List<Link> links});

/// A contents entry: its label, and the page it starts on.
typedef Entry = ({String label, int page});

/// One page of the book.
sealed class BookPage {
  const BookPage();

  factory BookPage.fromJson(JsonMap json) => switch (json['kind']) {
    'cover' => CoverPage.fromJson(json),
    'text' => TextPage.fromJson(json),
    'photo' => PhotoPage.fromJson(json),
    final kind => throw FormatException('Unknown kind of page: $kind'),
  };
}

/// The cover: the name, the line under it and the app's icon.
final class CoverPage extends BookPage {
  CoverPage.fromJson(JsonMap json)
    : title = json['title'] as String,
      tagline = json['tagline'] as String,
      icon = json['icon'] as String;

  final String title;
  final String tagline;

  /// The address of the app's icon.
  final String icon;
}

/// A page after the cover: a sheet of paper under a running head.
sealed class InsidePage extends BookPage {
  InsidePage.fromJson(JsonMap json) : head = json['head'] as String;

  /// The title of the chapter the page belongs to; empty before the first.
  final String head;
}

/// A page of text on the notebook's rows, top to bottom: heading,
/// paragraphs, a checked list, questions, contents entries, links and a
/// note.
final class TextPage extends InsidePage {
  TextPage.fromJson(super.json)
    : chapter = json['chapter'] as String,
      title = json['title'] as String,
      paras = [for (final p in _list(json['paras'])) _runs(p)],
      bullets = [for (final b in _list(json['bullets'])) _runs(b)],
      questions = [
        for (final q in _list(json['questions']))
          (
            question: (q as JsonMap)['question'] as String,
            answer: _runs(q['answer']),
            links: [for (final l in _list(q['links'])) _link(l)],
          ),
      ],
      entries = [
        for (final e in _list(json['entries']))
          (label: (e as JsonMap)['label'] as String, page: e['page'] as int),
      ],
      links = [for (final l in _list(json['links'])) _link(l)],
      note = json['note'] as String,
      super.fromJson();

  /// A small label above the title, such as "Chapter 2"; may be empty.
  final String chapter;

  /// May be empty, on a page that carries on from the one before.
  final String title;
  final List<List<Run>> paras;
  final List<List<Run>> bullets;
  final List<Question> questions;
  final List<Entry> entries;
  final List<Link> links;

  /// A quieter line at the end; may be empty.
  final String note;
}

/// A screenshot, with its caption.
final class PhotoPage extends InsidePage {
  PhotoPage.fromJson(super.json)
    : src = json['src'] as String,
      aspect = (json['aspect'] as num).toDouble(),
      caption = json['caption'] as String,
      super.fromJson();

  final String src;

  /// Its width divided by its height.
  final double aspect;
  final String caption;
}

List<BookPage> _readPages() => [
  for (final page in _list(jsonDecode(_pagesJson.toDart)))
    BookPage.fromJson(page as JsonMap),
];

// ── The book ──────────────────────────────────────────────────────────────

/// Lets pages turn the book (contents entries).
class _Book extends InheritedWidget {
  const _Book({required this.goTo, required super.child});
  final void Function(int page) goTo;

  static _Book of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_Book>()!;

  @override
  bool updateShouldNotify(_Book old) => false;
}

class BookApp extends StatefulWidget {
  const BookApp({super.key, required this.pages});
  final List<BookPage> pages;

  @override
  State<BookApp> createState() => _BookAppState();
}

class _BookAppState extends State<BookApp> with SingleTickerProviderStateMixin {
  final _controller = PageTurnController();
  bool _isBook = true;
  bool _peeking = false;
  bool _stopPeek = false;
  Offset _peekAt = Offset.zero;
  final _peekClock = Stopwatch()..start();
  static const _peekPointer = 7777;

  /// The book's place in the drawing area, as last laid out.
  Rect _frame = Rect.zero;

  /// How many times wider than [_sheetWidth] the sheet is, so that the
  /// longest page fits on it. Null until the pages have been measured.
  double? _fit;

  /// What each measured page needs, by page index.
  final Map<int, double> _needs = {};
  bool _measuring = false;

  /// 1 while a book is closed: the cover then sits in the middle, where the
  /// open book's spine is. Slides to 0 as the book opens.
  late final AnimationController _closing = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 650),
    value: 1,
  );
  late final Animation<double> _closed = CurvedAnimation(
    parent: _closing,
    curve: const Cubic(.2, .7, .2, 1),
  );

  /// How far the book is moved sideways from its frame, in pixels.
  double get _shift => _isBook ? -0.25 * _frame.width * _closed.value : 0;

  void _setClosed(bool closed) {
    if (!_isBook) closed = false;
    closed ? _closing.forward() : _closing.reverse();
  }

  @override
  void initState() {
    super.initState();
    _controller.addListener(_report);
    // Let the HTML buttons, tabs and arrow keys turn the pages.
    globalContext['__bookNext'] = (() {
      if (_controller.isAttached && _controller.hasNextPage) {
        _controller.nextPage();
      }
    }).toJS;
    globalContext['__bookPrev'] = (() {
      if (_controller.isAttached && _controller.hasPreviousPage) {
        _controller.previousPage();
      }
    }).toJS;
    globalContext['__bookGoTo'] = ((JSNumber page) => _goTo(
      page.toDartInt,
    )).toJS;
    globalContext['__bookPeek'] = (() {
      _peek();
    }).toJS;
    // A reader's press ends the hint at once, so their own drag isn't
    // ignored while the pretend finger holds the page.
    globalContext['__bookPeekStop'] = (() {
      if (!_peeking) return;
      _stopPeek = true;
      _peeking = false;
      GestureBinding.instance.handlePointerEvent(
        PointerCancelEvent(
          pointer: _peekPointer,
          device: _peekPointer,
          kind: PointerDeviceKind.touch,
          position: _peekAt,
          timeStamp: _peekClock.elapsed,
        ),
      );
    }).toJS;
    // The home page moved the book within the drawing area.
    globalContext['__bookRelayout'] = (() {
      if (mounted) setState(() {});
    }).toJS;
  }

  /// Picks the one sheet size for the whole book, once every page has been
  /// measured, then shows the book.
  void _settleFit() {
    if (_fit != null || !mounted) return;
    var fit = 1.0;
    for (final need in _needs.values) {
      if (need > fit) fit = need;
    }
    if (fit > _maxFit) {
      _console(
        'warn',
        'On the Docket book: the longest page needs '
            '${fit.toStringAsFixed(2)}x the sheet, more than $_maxFit; '
            'it will be cut off.',
      );
      fit = _maxFit;
    }
    setState(() => _fit = fit);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _ready.callAsFunction();
      _report();
    });
  }

  /// Lays every text page out, unseen, on the starting sheet; each one
  /// reports how much larger the sheet would have to be for it to fit.
  /// Photo pages fit any page.
  Widget _measure(Size sheet, bool isBook) {
    if (!_measuring) {
      _measuring = true;
      WidgetsBinding.instance.addPostFrameCallback((_) => _settleFit());
    }
    return Offstage(
      child: Stack(
        children: [
          for (final (i, page) in widget.pages.indexed)
            if (page is TextPage)
              OverflowBox(
                alignment: Alignment.topLeft,
                minWidth: sheet.width,
                maxWidth: sheet.width,
                minHeight: sheet.height,
                maxHeight: sheet.height,
                child: _Paper(
                  page: page,
                  index: i,
                  isBook: isBook,
                  sheet: sheet,
                  onNeed: (need) => _needs[i] = need,
                ),
              ),
        ],
      ),
    );
  }

  void _goTo(int page) {
    if (!_controller.isAttached) return;
    if (page < 0 || page >= widget.pages.length || page == _controller.page) {
      return;
    }
    _controller.animateToPage(page);
  }

  /// Lifts the corner of the page a little and lets it fall back, as a hint
  /// that the page can be dragged. Done with a pretend finger, so it is the
  /// package's own drag doing the work.
  Future<void> _peek() async {
    if (_peeking || !_controller.isAttached || !_controller.hasNextPage) return;
    if (_frame.isEmpty) return;
    _peeking = true;
    _stopPeek = false;
    final binding = GestureBinding.instance;
    const pointer = _peekPointer;
    final book = _frame.shift(Offset(_shift, 0));
    final start = Offset(book.right - 3, book.top + book.height * 0.88);
    final reach = Offset(
      -book.width * (_isBook ? 0.085 : 0.16),
      -book.height * 0.035,
    );
    _peekAt = start;
    binding.handlePointerEvent(
      PointerDownEvent(
        pointer: pointer,
        device: pointer,
        kind: PointerDeviceKind.touch,
        position: start,
        timeStamp: _peekClock.elapsed,
      ),
    );
    const steps = 20;
    for (var i = 1; i <= steps; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 22));
      if (_stopPeek) return; // the reader took over; already cancelled
      final p = start + reach * Curves.easeOut.transform(i / steps);
      binding.handlePointerEvent(
        PointerMoveEvent(
          pointer: pointer,
          device: pointer,
          kind: PointerDeviceKind.touch,
          position: p,
          delta: p - _peekAt,
          timeStamp: _peekClock.elapsed,
        ),
      );
      _peekAt = p;
    }
    // Hold still before letting go, so it doesn't count as a flick.
    await Future<void>.delayed(const Duration(milliseconds: 320));
    if (_stopPeek) return;
    binding.handlePointerEvent(
      PointerUpEvent(
        pointer: pointer,
        device: pointer,
        kind: PointerDeviceKind.touch,
        position: _peekAt,
        timeStamp: _peekClock.elapsed,
      ),
    );
    _peeking = false;
  }

  void _report() {
    if (!_controller.isAttached) return;
    globalContext.callMethodVarArgs('__bookPageChanged'.toJS, [
      _controller.page.toJS,
      widget.pages.length.toJS,
      _isBook.toJS,
      _controller.hasPreviousPage.toJS,
      _controller.hasNextPage.toJS,
    ]);
  }

  @override
  void dispose() {
    _closing.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return WidgetsApp(
      color: _accent,
      debugShowCheckedModeBanner: false,
      builder: (context, _) => _Book(
        goTo: _goTo,
        child: DefaultTextStyle(
          style: const TextStyle(
            fontFamily: _body,
            color: _ink,
            fontSize: _textSize,
            height: 1.6,
          ),
          child: LayoutBuilder(
            builder: (context, box) {
              // The drawing area is larger than the book: the home page says
              // where in it the book's frame is. A frame with no size has no
              // book to draw; the home page asks for a new layout when the
              // frame moves (__bookRelayout).
              final frame = _readFrame();
              if (frame == null) return const SizedBox.shrink();
              _frame = frame;
              // A wide frame holds two facing pages, a tall one a single page
              // (phones).
              final isBook = frame.width > frame.height;
              if (isBook != _isBook) {
                _isBook = isBook;
                final closed =
                    isBook &&
                    (!_controller.isAttached || _controller.page == 0);
                _closing.value = closed ? 1 : 0;
                WidgetsBinding.instance.addPostFrameCallback((_) => _report());
              }
              final pageWidth = isBook ? frame.width / 2 : frame.width;
              // Type is sized by scaling the whole page (see _sheetWidth), not
              // by the browser's text scale, so pages measure the same as they
              // draw.
              final media = MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.noScaling);
              final fit = _fit;
              if (fit == null) {
                final aspect = pageWidth / frame.height;
                return MediaQuery(
                  data: media,
                  child: _measure(
                    Size(_sheetWidth, _sheetWidth / aspect),
                    isBook,
                  ),
                );
              }
              final view = MediaQuery(
                data: media,
                child: PageTurnView.builder(
                  controller: _controller,
                  layout: isBook
                      ? const PageTurnLayout.book(cover: true)
                      : const PageTurnLayout.single(),
                  style: PageTurnStyle(
                    backgroundColor: _paper,
                    shadowOpacity: 0.6,
                    // The shadow falls on the table around the book too.
                    shadowBeyondPage: true,
                    segments: isBook ? 100 : 72,
                  ),
                  preloadPages: 2,
                  // A drag that starts within 15% of a page's free edge takes
                  // hold of the edge itself.
                  drag: const PageTurnDrag(freeEdgeGrip: 0.15),
                  onTurnStart: (d) {
                    // A turn from the buttons, tabs or contents slides a closed
                    // book to the middle (or back) as it turns; a drag waits
                    // until it lands, so the page stays under the finger.
                    if (d.cause != PageTurnCause.drag) _setClosed(d.to == 0);
                    _turn.callAsFunction(
                      null,
                      'start'.toJS,
                      d.from.toJS,
                      d.to.toJS,
                      d.cause.name.toJS,
                    );
                  },
                  onTurnEnd: (d) {
                    _setClosed(d.page == 0);
                    _turn.callAsFunction(
                      null,
                      'end'.toJS,
                      d.page.toJS,
                      d.page.toJS,
                      d.completed.toString().toJS,
                    );
                    _report();
                  },
                  itemCount: widget.pages.length,
                  itemBuilder: (context, i) => switch (widget.pages[i]) {
                    // The cover sizes itself to the page already.
                    final CoverPage cover => _Cover(page: cover),
                    final InsidePage page => _Sheet(
                      fit: fit,
                      child: _Paper(page: page, index: i, isBook: isBook),
                    ),
                  },
                ),
              );
              return Stack(
                children: [
                  AnimatedBuilder(
                    animation: _closed,
                    builder: (context, child) => Positioned(
                      left: frame.left + _shift,
                      top: frame.top,
                      width: frame.width,
                      height: frame.height,
                      child: child!,
                    ),
                    child: view,
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

// ── A sheet of paper ──────────────────────────────────────────────────────

/// One sheet of paper: running head, content and page number.
class _Paper extends StatelessWidget {
  const _Paper({
    required this.page,
    required this.index,
    required this.isBook,
    this.sheet = Size.zero,
    this.onNeed,
  });
  final InsidePage page;
  final int index;
  final bool isBook;

  /// While measuring: the sheet the page is laid out on, and where to report
  /// how much larger it would have to be for the page to fit.
  final Size sheet;
  final ValueChanged<double>? onNeed;

  @override
  Widget build(BuildContext context) {
    final measuring = onNeed != null;
    // Left-hand pages carry odd numbers.
    final onLeft = isBook && index.isOdd;
    final align = !isBook
        ? TextAlign.center
        : onLeft
        ? TextAlign.left
        : TextAlign.right;
    final content = switch (page) {
      final PhotoPage photo => _Plate(page: photo),
      final TextPage text => _Flow(page: text),
    };
    const small = TextStyle(fontSize: 11, color: _inkSoft, height: 1);
    Widget area = measuring
        ? _FitProbe(sheet: sheet, onNeed: onNeed!, child: content)
        : content;
    // Notebook paper: rules run down the whole page, under the content,
    // which keeps to the same rows.
    if (page is TextPage && !measuring) {
      area = Stack(
        children: [
          const Positioned.fill(child: _Ruling()),
          area,
        ],
      );
    }
    return DecoratedBox(
      decoration: BoxDecoration(
        color: _paper,
        border: Border.all(color: _paperEdge),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(30, 18, 30, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              onLeft || !isBook ? 'On the Docket' : page.head,
              textAlign: align,
              style: small,
            ),
            const SizedBox(height: 14),
            Expanded(child: ClipRect(child: area)),
            const SizedBox(height: 8),
            Text(
              '$index',
              textAlign: align,
              style: const TextStyle(fontSize: 11, color: _inkSoft),
            ),
          ],
        ),
      ),
    );
  }
}

/// Lays a page out on a sheet [fit] times [_sheetWidth] wide, shaped like
/// the page, and scales the sheet to the page's real size.
class _Sheet extends StatelessWidget {
  const _Sheet({required this.fit, required this.child});
  final double fit;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        // A page with no size has nothing to show.
        if (box.biggest.isEmpty) return const SizedBox.shrink();
        final width = _sheetWidth * fit;
        final height = width * box.maxHeight / box.maxWidth;
        return FittedBox(
          fit: BoxFit.fill,
          child: SizedBox(width: width, height: height, child: child),
        );
      },
    );
  }
}

/// Lays its child out at its natural height, and reports how many times
/// larger the sheet would have to be for the child to fit. The sheet's
/// margins, running head and page number keep their size on a larger sheet,
/// so a sheet k times as large gives the content (k - 1) sheets more room
/// each way.
///
/// Notebook rows (hand_drawn_toolkit's NotebookEntry) report no intrinsic
/// height, so the content is laid out at each trial size instead.
class _FitProbe extends SingleChildRenderObjectWidget {
  const _FitProbe({required this.sheet, required this.onNeed, super.child});
  final Size sheet;
  final ValueChanged<double> onNeed;

  @override
  _RenderFitProbe createRenderObject(BuildContext context) =>
      _RenderFitProbe(sheet, onNeed);

  @override
  void updateRenderObject(BuildContext context, _RenderFitProbe probe) {
    probe
      ..sheet = sheet
      ..onNeed = onNeed;
  }
}

class _RenderFitProbe extends RenderProxyBox {
  _RenderFitProbe(this.sheet, this.onNeed);
  Size sheet;
  ValueChanged<double> onNeed;

  @override
  void performLayout() {
    size = constraints.biggest;
    final content = child;
    if (content == null) return;
    final width = constraints.maxWidth;
    final height = constraints.maxHeight;
    bool fits(double k) {
      content.layout(
        BoxConstraints(maxWidth: width + (k - 1) * sheet.width),
        parentUsesSize: true,
      );
      return content.size.height <= height + (k - 1) * sheet.height + 0.5;
    }

    var need = 1.0;
    if (!fits(1)) {
      // Search up to twice _maxFit, so that how much an overlong page needs
      // can be reported.
      var low = 1.0, high = 2 * _maxFit;
      for (var i = 0; i < 16; i++) {
        final mid = (low + high) / 2;
        if (fits(mid)) {
          high = mid;
        } else {
          low = mid;
        }
      }
      need = high;
    }
    content.layout(BoxConstraints(maxWidth: width));
    onNeed(need);
  }
}

/// Hand-drawn rules down the whole page, one under each row, like the
/// app's day pages.
class _Ruling extends StatelessWidget {
  const _Ruling();

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        final rows = (box.maxHeight / _row).floor();
        // Each rule is drawn across the middle of a band this tall, centred
        // on the bottom of its row.
        const band = 8.0;
        return Stack(
          children: [
            for (var k = 1; k <= rows; k++)
              Positioned(
                left: -8,
                right: -8,
                top: k * _row - band / 2,
                height: band,
                child: Center(
                  child: HandDrawnDivider(
                    color: _rule,
                    thickness: 1,
                    irregularity: 0.8,
                    seed: 40 + k,
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

/// Makes its child a whole number of rows tall, so what follows starts on a
/// rule (notebook paper only).
class _Rows extends SingleChildRenderObjectWidget {
  const _Rows({this.paper = false, super.child});

  /// Whether to cover the rules inside it (all but the one along its bottom)
  /// with paper, as far out as the rules reach.
  final bool paper;

  @override
  _RenderRows createRenderObject(BuildContext context) =>
      _RenderRows()..paper = paper;

  @override
  void updateRenderObject(BuildContext context, _RenderRows renderObject) =>
      renderObject.paper = paper;
}

class _RenderRows extends RenderProxyBox {
  bool _covers = false;
  set paper(bool value) {
    if (value == _covers) return;
    _covers = value;
    markNeedsPaint();
  }

  @override
  void performLayout() {
    final content = child!;
    content.layout(constraints.loosen(), parentUsesSize: true);
    final rows = math.max(1, (content.size.height / _row - 0.02).ceil());
    size = constraints.constrain(Size(constraints.maxWidth, rows * _row));
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (_covers) {
      context.canvas.drawRect(
        Rect.fromLTRB(
          offset.dx - 8,
          offset.dy,
          offset.dx + size.width + 8,
          offset.dy + size.height - 5,
        ),
        Paint()..color = _paper,
      );
    }
    super.paint(context, offset);
  }
}

// ── What goes on a page ───────────────────────────────────────────────────

/// A page's content, top to bottom: heading, paragraphs, a checked list,
/// questions with their answers, contents entries and links.
class _Flow extends StatelessWidget {
  const _Flow({required this.page});
  final TextPage page;

  @override
  Widget build(BuildContext context) {
    final children = <Widget>[
      if (page.title.isNotEmpty) _Heading(page: page),
      for (final p in page.paras) _Para(runs: p),
      for (final b in page.bullets) _Bullet(runs: b),
      for (final (i, q) in page.questions.indexed) ...[
        if (i > 0) const SizedBox(height: _row),
        _Para(runs: [Run(q.question, bold: true)]),
        _Para(runs: q.answer),
        for (final link in q.links) _LinkRow(link: link),
      ],
      for (final entry in page.entries) _ContentsEntry(entry: entry),
      for (final link in page.links) _LinkRow(link: link),
      if (page.note.isNotEmpty) ...[
        const SizedBox(height: _row),
        _Para(runs: [Run(page.note)], soft: true),
      ],
    ];
    return HandDrawnNotebook(
      lineHeight: _row,
      // The page draws the rules (see _Ruling), so rows drawn by the
      // entries would only draw them twice.
      lineColor: const Color(0x00000000),
      paperColor: null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: children,
      ),
    );
  }
}

/// Chapter label, title and a short rule.
class _Heading extends StatelessWidget {
  const _Heading({required this.page});
  final TextPage page;

  @override
  Widget build(BuildContext context) {
    final heading = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (page.chapter.isNotEmpty)
          Text(
            page.chapter,
            style: const TextStyle(
              fontSize: 12.5,
              height: 1.3,
              color: _accentText,
              fontWeight: FontWeight.w600,
            ),
          ),
        Text(
          page.title,
          style: const TextStyle(
            fontFamily: _display,
            fontSize: 36,
            fontWeight: FontWeight.w700,
            height: 1.05,
            color: _ink,
          ),
        ),
        const SizedBox(height: 4),
        const SizedBox(
          width: 72,
          child: HandDrawnDivider(
            color: _accent,
            thickness: 2.4,
            irregularity: 1.8,
          ),
        ),
        const SizedBox(height: 6),
      ],
    );
    // The heading sits in the page's top margin: paper covers the rules
    // inside it, but not the one along its bottom.
    return _Rows(paper: true, child: heading);
  }
}

/// A paragraph, on the notebook's rows.
class _Para extends StatelessWidget {
  const _Para({required this.runs, this.soft = false});
  final List<Run> runs;
  final bool soft;

  @override
  Widget build(BuildContext context) {
    final style = soft
        ? const TextStyle(color: _inkSoft, fontSize: 13.5)
        : null;
    return DefaultTextStyle.merge(
      style: style,
      child: NotebookEntry(
        children: [
          for (final r in runs)
            r.bold ? NotebookSpan(r.text, style: _bold) : r.text,
        ],
      ),
    );
  }
}

/// A list item, marked like a finished task in the app: a filled square
/// with a check.
class _Bullet extends StatelessWidget {
  const _Bullet({required this.runs});
  final List<Run> runs;

  static const _indent = 26.0;

  @override
  Widget build(BuildContext context) {
    return NotebookEntry(
      indent: _indent,
      firstRowIndent: 0,
      fit: NotebookFit.clip,
      children: [
        const SizedBox(
          width: _indent,
          height: _row,
          child: Align(
            alignment: Alignment.centerLeft,
            child: HandDrawnStatusSquare(
              color: _check,
              isFilled: true,
              indicator: StatusIndicator.check,
              size: 14,
            ),
          ),
        ),
        for (final r in runs)
          r.bold ? NotebookSpan(r.text, style: _bold) : r.text,
      ],
    );
  }
}

/// A contents entry: its label and the page it starts on. Turns the book
/// there when pressed.
class _ContentsEntry extends StatelessWidget {
  const _ContentsEntry({required this.entry});
  final Entry entry;

  @override
  Widget build(BuildContext context) {
    final goTo = _Book.of(context).goTo;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => goTo(entry.page),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: SizedBox(
          height: _row,
          child: Row(
            children: [
              Expanded(child: Text(entry.label)),
              const SizedBox(width: 12),
              Text(
                '${entry.page}',
                style: const TextStyle(
                  color: _accentText,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A link, one to a row: an arrow and its label. Opens like a plain link.
class _LinkRow extends StatelessWidget {
  const _LinkRow({required this.link});
  final Link link;

  @override
  Widget build(BuildContext context) {
    const style = TextStyle(color: _accentText, fontWeight: FontWeight.w600);
    final row = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => _navigate.callAsFunction(null, link.href.toJS),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: SizedBox(
          height: _row,
          child: Row(
            children: [
              const Text('→  ', style: style),
              Flexible(child: Text(link.label, style: style)),
            ],
          ),
        ),
      ),
    );
    return Align(alignment: Alignment.centerLeft, child: row);
  }
}

// ── Cover and plates ──────────────────────────────────────────────────────

/// The cover: cream, with a red cloth spine along the binding and a
/// hand-drawn frame holding the name in ink, the tagline and the app's icon.
/// The red is only an accent.
class _Cover extends StatelessWidget {
  const _Cover({required this.page});
  final CoverPage page;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        final w = box.maxWidth;
        final title = Text(
          page.title,
          textAlign: TextAlign.center,
          textScaler: TextScaler.noScaling,
          style: TextStyle(
            fontFamily: _display,
            fontSize: w * 0.13,
            fontWeight: FontWeight.w700,
            color: _ink,
            height: 1.0,
          ),
        );
        final underline = SizedBox(
          width: w * 0.24,
          child: const HandDrawnDivider(
            color: _accent,
            thickness: 2.6,
            irregularity: 1.8,
          ),
        );
        final tagline = Text(
          page.tagline,
          textAlign: TextAlign.center,
          textScaler: TextScaler.noScaling,
          style: TextStyle(fontSize: w * 0.042, color: _inkSoft, height: 1.45),
        );
        final icon = Expanded(
          child: Center(
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: w * 0.5),
              child: AspectRatio(
                aspectRatio: 1,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(w * 0.09),
                    boxShadow: const [
                      BoxShadow(
                        color: Color(0x30000000),
                        blurRadius: 12,
                        offset: Offset(0, 4),
                      ),
                    ],
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(w * 0.09),
                    child: Image.network(page.icon, fit: BoxFit.cover),
                  ),
                ),
              ),
            ),
          ),
        );

        return ColoredBox(
          color: _paper,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // The cloth spine, along the binding.
              Container(
                width: w * 0.075,
                decoration: const BoxDecoration(
                  color: _accent,
                  border: Border(right: BorderSide(color: _accentText)),
                ),
              ),
              Expanded(
                child: Padding(
                  padding: EdgeInsets.all(w * 0.045),
                  child: HandDrawnContainer(
                    backgroundColor: const Color(0x00000000),
                    strokeColor: _paperEdge,
                    strokeWidth: 1.4,
                    padding: EdgeInsets.fromLTRB(
                      w * 0.05,
                      w * 0.09,
                      w * 0.05,
                      w * 0.07,
                    ),
                    child: SizedBox.expand(
                      child: Column(
                        children: [
                          title,
                          SizedBox(height: w * 0.02),
                          underline,
                          SizedBox(height: w * 0.035),
                          tagline,
                          SizedBox(height: w * 0.05),
                          icon,
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// A plate: a screenshot in a hand-drawn frame, with its caption.
class _Plate extends StatelessWidget {
  const _Plate({required this.page});
  final PhotoPage page;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: Center(
            child: AspectRatio(
              aspectRatio: page.aspect,
              child: HandDrawnContainer(
                backgroundColor: _paper,
                strokeColor: _paperEdge,
                padding: const EdgeInsets.all(6),
                child: Image.network(page.src, fit: BoxFit.contain),
              ),
            ),
          ),
        ),
        const SizedBox(height: 10),
        Text(
          page.caption,
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 13, color: _inkSoft),
        ),
      ],
    );
  }
}
