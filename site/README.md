# The website

The site at https://docket.resengi.io. The home page is a book, drawn by a small Flutter web app with the `page_turn_animation` package. The other pages (privacy policy, support, feedback and "page not found") are plain HTML and CSS.

## What's here

| Path | What it is |
| --- | --- |
| `web/` | Everything the site publishes as it is: the pages, their CSS and scripts, the fonts and the images. |
| `web/index.html` | The home page. The book's pages are the `<section>`s in `#book-source`. |
| `web/book-host.js`, `web/book.css`, `web/flutter_bootstrap.js` | Load the book into the home page and work its controls. |
| `lib/main.dart` | The Flutter app that draws the book. |

Each page has its own copy of the shared head, top bar and footer, so a change to one of them goes into every page that has it.

The fonts in `web/fonts/` are Latin subsets of Gaegu and Mali, the faces the app bundles, under the SIL Open Font License; each face's licence is beside it. The icon, like the app's name, isn't licensed with the code: see [`TRADEMARKS.md`](../TRADEMARKS.md).

## Building

You need Flutter at the version `FLUTTER_VERSION` names in `.github/actions/flutter/action.yml`. From `site/`:

```bash
flutter pub get
flutter build web --release --no-web-resources-cdn --no-source-maps
```

The finished site is in `build/web/`. `--no-web-resources-cdn` makes the site serve Flutter's renderer and fallback font itself, so the book never fetches them from Google.

To preview it, serve `build/web/` with any static file server. Links like `/privacy` work only on GitHub Pages, which serves `privacy.html` at `/privacy`; locally, add `.html`.

## Publishing

`.github/workflows/pages.yml` builds the site the same way and publishes `build/web/` to GitHub Pages, on a push to `main` that changes `site/`, the workflow or the Flutter action it uses (`.github/actions/flutter/`), or when run by hand. It runs only in the `resengi` repository, never in a fork. The custom domain is set in the repository's Pages settings.

The app links to `/privacy`, `/support` and `/feedback`, so those pages keep their file names. GitHub Pages shows `404.html` for any address it doesn't have; its script sends those three addresses with a trailing slash (`/privacy/`) on to the address without it.

## The book's pages

`book-host.js` reads the `<section>`s in `#book-source` and hands them to the book. Without JavaScript, after "Read as text", and for screen readers, the same sections read as text. Each section is one page, in order:

- `data-kind`: `cover` (the first section, and only the first), `text` or `photo`.
- `id` (optional): lets contents entries and other pages link to it.
- `data-chapter` (optional): a small label above the title, such as "Chapter 2".
- `data-tab` (optional): adds a tab on the book's edge that opens this page.

What each kind reads:

- **cover**: an `<h1>` (the title), a `<p>` (the line under it) and an `<img>` (the app's icon).
- **text**, each part optional, drawn in this order: an `<h2>`; `<p>` paragraphs, with `<strong>` for bold; a `<ul>` of points; a `<dl>` of questions (`<dt>`) and answers (`<dd>`); an `<ol>` of links to other sections' ids, drawn as a table of contents with page numbers; links (`<a>`) directly in the section, one to a row; and a `<p class="note">`.
- **photo**: a `<figure>` with an `<img>` that has `width` and `height`, and a `<figcaption>`.

Markup the book can't draw is reported in the browser's console, and the home page then shows the pages as text. Every page is laid out at one size: if the longest page doesn't fit, the type shrinks on every page, and a page that still doesn't fit is cut off, with a warning in the console. A character the fonts lack shows in Flutter's fallback font, or not at all.
