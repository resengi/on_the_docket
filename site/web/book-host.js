// The home page's book. Loads the book when it comes near the screen; no
// click needed. The book draws the pages written in #book-source, which is
// also what screen readers, search engines and visitors without JavaScript
// read. First-party, and it stores nothing.
(function () {
  const source = document.getElementById('book-source');
  const book = document.querySelector('.book');

  // Shows the article in the book's place: when the book's pages can't be
  // read, or the book doesn't load.
  const showArticle = () => {
    document.documentElement.classList.remove('js');
    book.dataset.state = 'failed';
    document.querySelector('.book-mode')?.remove();
    source.querySelectorAll('a').forEach((a) => a.removeAttribute('tabindex'));
  };

  try {
    setUp();
  } catch (e) {
    console.error(`On the Docket book: ${e.message}`);
    showArticle();
  }

  function setUp() {
    const host = book.querySelector('[data-book-host]');
    const frame = book.querySelector('.book-frame');
    const prev = book.querySelector('.book-prev');
    const next = book.querySelector('.book-next');
    const pos = book.querySelector('.book-pos');
    const tabsBox = book.querySelector('.book-tabs');
    const reducedMotion = matchMedia('(prefers-reduced-motion: reduce)').matches;
    const home = book.closest('.home-book');
    const { fontBase, bookBase } = host.dataset;
    if (!fontBase || !bookBase) throw new Error('the book host needs data-font-base and data-book-base');
    const sections = [...source.querySelectorAll(':scope > section')];
    window.__bookPages = JSON.stringify(readPages(sections));

    // The book starts closed, on its cover.
    book.classList.add('is-closed');

    // Where the site keeps its fonts: the book loads the same files as the
    // stylesheet, so each is downloaded once.
    window.__bookFontBase = fontBase;

    // The hidden article's links shouldn't take keyboard focus while the book
    // is showing; screen readers still read them.
    const linksFocusable = (on) => source.querySelectorAll('a').forEach((a) => {
      if (on) a.removeAttribute('tabindex'); else a.setAttribute('tabindex', '-1');
    });
    linksFocusable(false);

    // "Read as text" swaps the book for the same pages as plain text. Two
    // buttons do it: a quiet one under the book, and one at the top of the
    // page that shows only while it has keyboard focus, so it's the first
    // stop when tabbing in. While the text shows, the one at the top stays in
    // view and reads "Back to the book".
    let textMode = false;
    const modeBtn = document.createElement('button');
    modeBtn.type = 'button';
    modeBtn.className = 'book-mode';
    modeBtn.textContent = 'Read as text';
    const textBtn = book.querySelector('.book-text');
    // Where focus goes back to when the book returns.
    let cameFrom = modeBtn;
    // Switching leaves the page scrolled where it was. Left to itself, the
    // browser would move it to keep what was on screen in view (scroll
    // anchoring), and the text it shows is much longer than the book. Focus
    // moves without scrolling too.
    document.documentElement.style.overflowAnchor = 'none';
    const setTextMode = (on) => {
      const x = scrollX;
      const y = scrollY;
      textMode = on;
      home.classList.toggle('is-text', on);
      modeBtn.textContent = on ? 'Back to the book' : 'Read as text';
      linksFocusable(on);
      if (on) {
        modeBtn.focus({ preventScroll: true });
      } else {
        setVw();
        cameFrom.focus({ preventScroll: true });
      }
      scrollTo(x, y);
    };
    modeBtn.addEventListener('click', () => {
      if (!textMode) cameFrom = modeBtn;
      setTextMode(!textMode);
    });
    textBtn.addEventListener('click', () => {
      cameFrom = textBtn;
      setTextMode(true);
    });
    home.prepend(modeBtn);

    // Flutter's drawing area is hidden from screen readers, who read the
    // article instead, so nothing Flutter adds should take keyboard focus
    // either. Flutter makes its view focusable, and adds an "Enable
    // accessibility" button at the end of the page; keep both out of the way.
    const keepOutOfTabOrder = () => {
      host.querySelectorAll('[tabindex]:not([tabindex="-1"])').forEach((el) => el.setAttribute('tabindex', '-1'));
      document.querySelectorAll('body > flt-semantics-placeholder').forEach((el) => {
        if (el.getAttribute('tabindex') !== '-1') el.setAttribute('tabindex', '-1');
        if (!el.hasAttribute('aria-hidden')) el.setAttribute('aria-hidden', 'true');
      });
    };
    const watchFlutter = new MutationObserver(keepOutOfTabOrder);
    watchFlutter.observe(host, { subtree: true, childList: true, attributes: true, attributeFilter: ['tabindex'] });
    watchFlutter.observe(document.body, { childList: true });

    // Where the book sits in Flutter's drawing area, which is wider and taller
    // than the book: [left, top, width, height] in CSS pixels.
    window.__bookFrame = () => {
      const f = frame.getBoundingClientRect();
      const h = host.getBoundingClientRect();
      return [f.left - h.left, f.top - h.top, f.width, f.height];
    };

    // Flutter's drawing area lies over the page around the book but takes no
    // clicks (pointer-events: none), so the tabs, buttons and links under it
    // still work. Presses on the book itself land on this grip, which sits
    // inside Flutter's view element: Flutter listens there for presses, moves
    // and releases, so they reach it as they are. The grip holds on to the
    // pointer, so a drag carries on past the book's edge.
    const grip = document.createElement('div');
    grip.className = 'book-grip';
    const placeGrip = () => {
      let [x, y, w, h] = window.__bookFrame();
      // A closed two-page book shows only its cover, in the middle: the tabs
      // beside it must stay clickable.
      if (w > h && book.classList.contains('is-closed')) { x += w / 4; w /= 2; }
      Object.assign(grip.style, { left: x + 'px', top: y + 'px', width: w + 'px', height: h + 'px' });
    };
    const attachGrip = () => {
      const view = host.querySelector('flutter-view');
      if (grip.parentNode !== view) view.append(grip);
      placeGrip();
    };
    // The book has nothing to scroll: let the mouse wheel scroll the page.
    grip.addEventListener('wheel', (e) => e.stopPropagation(), { passive: true });
    grip.addEventListener('pointerdown', (e) => {
      interacted = true;
      window.__bookPeekStop(); // the reader's own drag wins over the hint
      grip.setPointerCapture(e.pointerId);
    });

    // Keep --vw (the window's width without its scrollbar) current, and tell
    // the book when it may have moved. Watching the root element also catches
    // a scrollbar appearing or going away.
    let relayout = 0;
    const root = document.documentElement;
    const setVw = () => {
      const vw = root.clientWidth + 'px';
      if (root.style.getPropertyValue('--vw') !== vw) root.style.setProperty('--vw', vw);
      cancelAnimationFrame(relayout);
      relayout = requestAnimationFrame(() => {
        if (grip.isConnected) attachGrip();
        window.__bookRelayout?.();
      });
    };
    setVw();
    new ResizeObserver(setVw).observe(root);

    // Chapter tabs on the book's edge.
    // On narrow screens the tabs share the page's edge in proportion to the
    // length of each label, kept on one line, and the labels' font is sized so
    // they all fit (see book.css).
    const measure = (() => {
      const c = document.createElement('canvas').getContext('2d');
      return (t) => { c.font = '100px Mali, sans-serif'; return c.measureText(t).width / 100; };
    })();
    const sizeTabs = () => {
      let total = 0;
      tabs.forEach((b) => {
        const em = measure(b.textContent);
        total += em;
        b.style.setProperty('--len', em.toFixed(3));
      });
      tabsBox.style.setProperty('--total-em', total.toFixed(3));
      tabsBox.style.setProperty('--tabs', tabs.length);
    };
    // The first tab goes back to the cover.
    const chapters = [
      { label: 'Cover', page: 0 },
      ...sections.map((s, page) => ({ label: s.dataset.tab, page })).filter((c) => c.label),
    ];
    // A tab chosen before the book has loaded is turned to once it has.
    let pending = null;
    // The tab last pressed; any other way of turning forgets it.
    let chosen = -1;
    const goTo = (page) => {
      interacted = true;
      if (ready) window.__bookGoTo(page); else pending = page;
    };
    const tabs = chapters.map((c, i) => {
      const b = document.createElement('button');
      b.type = 'button';
      b.textContent = c.label;
      b.addEventListener('click', () => { chosen = i; goTo(c.page); markTab(); });
      tabsBox.append(b);
      return b;
    });
    sizeTabs();
    // Measured again in Mali once it has loaded; until then, and if it never
    // does, in the fallback font.
    document.fonts.load('10px Mali').then(sizeTabs, () => {});

    let interacted = false;
    let ready = false;
    // Someone already pressing or tabbing through the book needs no hint.
    book.addEventListener('pointerdown', () => { interacted = true; });
    book.addEventListener('focusin', () => { interacted = true; });

    window.__bookReady = () => {
      // Wait two frames so the first picture is on screen before fading in.
      requestAnimationFrame(() => requestAnimationFrame(() => {
        attachGrip();
        keepOutOfTabOrder();
        book.dataset.state = 'ready';
        ready = true;
        clearTimeout(watchdog);
        loadWatch.disconnect();
        if (pending !== null) window.__bookGoTo(pending);
        pending = null;
        maybePeek();
      }));
    };

    // The page buttons are marked unavailable rather than disabled, so one
    // that runs out of pages keeps the keyboard focus.
    const setAvailable = (button, on) => button.setAttribute('aria-disabled', String(!on));
    const available = (button) => button.getAttribute('aria-disabled') !== 'true';

    window.__bookPageChanged = (page, count, isBook, hasPrev, hasNext) => {
      setAvailable(prev, hasPrev);
      setAvailable(next, hasNext);
      const last = count - 1;
      // In a book a page is shown with its facing page; left pages are odd.
      const left = isBook ? (page % 2 === 1 ? page : page - 1) : page;
      const right = isBook ? Math.min(left + 1, last) : page;
      pos.textContent = page === 0 ? 'Cover'
        : left === right ? `Page ${left} of ${last}` : `Pages ${left}–${right} of ${last}`;
      shown = { page, left, right };
      markTab();
    };

    // Mark the chapter on show: the first one that starts on a visible page
    // or, if none starts here, the one these pages belong to. When two
    // chapters start on one spread, a tab just pressed keeps its mark (the
    // book doesn't turn for it, so the tab marks itself).
    let shown = null;
    function markTab() {
      if (!shown) return;
      const { page, left, right } = shown;
      const starts = (i) => i > 0 && chapters[i].page >= left && chapters[i].page <= right;
      let here = chapters.findIndex((c, i) => starts(i));
      if (here < 0) chapters.forEach((c, i) => { if (i > 0 && c.page <= right) here = i; });
      if (chosen > 0 && starts(chosen)) here = chosen;
      // The Cover tab is marked only while the cover is on show.
      if (page === 0) here = 0;
      tabs.forEach((b, i) => {
        b.classList.toggle('is-here', i === here);
        if (i === here) b.setAttribute('aria-current', 'true'); else b.removeAttribute('aria-current');
      });
    }

    // Open links the way a plain link would.
    window.__bookNavigate = (href) => {
      if (!href || href === '#') return;
      const a = document.createElement('a');
      a.href = href;
      document.body.append(a);
      a.click();
      a.remove();
    };

    // Slide a closed book to the middle, and an open one back. A turn made
    // with a button slides while it turns; a drag slides once it lands, so the
    // page stays under the finger. Flutter moves its drawing the same way.
    window.__bookTurn = (phase, from, to, cause) => {
      if (cause === 'drag' && !peeking) { interacted = true; chosen = -1; }
      if (phase === 'start' && cause !== 'drag') book.classList.toggle('is-closed', to === 0);
      if (phase === 'end') book.classList.toggle('is-closed', to === 0);
      if (grip.isConnected) placeGrip();
    };

    prev.addEventListener('click', () => { if (available(prev)) { interacted = true; chosen = -1; window.__bookPrev(); } });
    next.addEventListener('click', () => { if (available(next)) { interacted = true; chosen = -1; window.__bookNext(); } });

    // Arrow keys turn pages while the book is ready and mostly on screen (and
    // not while someone is typing in a form field).
    let inView = false;
    new IntersectionObserver(([e]) => {
      inView = e.intersectionRatio > 0.6;
      maybePeek();
    }, { threshold: [0, 0.6, 1] }).observe(frame);
    document.addEventListener('keydown', (e) => {
      if (!ready || !inView || textMode || e.altKey || e.ctrlKey || e.metaKey) return;
      if (e.target.closest('input, textarea, select, [contenteditable]')) return;
      if (e.key === 'ArrowRight') { interacted = true; chosen = -1; window.__bookNext(); e.preventDefault(); }
      if (e.key === 'ArrowLeft') { interacted = true; chosen = -1; window.__bookPrev(); e.preventDefault(); }
    });

    // The first time the book is properly on screen, lift its corner a little
    // as a hint that it can be turned. Once only, and not with reduced motion.
    let peeked = false;
    let peeking = false;
    function maybePeek() {
      if (peeked || !ready || !inView || interacted || reducedMotion) return;
      peeked = true;
      setTimeout(() => {
        if (!inView || interacted) return;
        peeking = true;
        window.__bookPeek();
        setTimeout(() => { peeking = false; }, 1500);
      }, 700);
    }

    // If the book can't load, the article stays. The book gives up only once
    // nothing has arrived for 20 seconds: on a slow connection its few
    // megabytes can take longer than that in all, and the book should still
    // open once they're in. The book is fetched after the page has loaded,
    // so what arrives from then on is the book's.
    let watchdog = 0;
    const giveUp = (why) => {
      clearTimeout(watchdog);
      loadWatch.disconnect();
      console.error(`On the Docket book: ${why}`);
      showArticle();
    };
    // The book itself reports why first.
    window.__bookFailed = () => giveUp('it could not start');
    const stillLoading = () => {
      clearTimeout(watchdog);
      watchdog = setTimeout(() => giveUp('nothing of it arrived for 20 seconds'), 20000);
    };
    const loadWatch = new PerformanceObserver(stillLoading);

    // Fetch the book when it's within a screen or so of view, and only once
    // the page itself has loaded: its few megabytes then don't keep the
    // browser showing the page as still loading. The cover is on show
    // meanwhile.
    let started = false;
    const start = () => {
      if (started) return;
      started = true;
      if (document.readyState === 'complete') fetchBook();
      else window.addEventListener('load', fetchBook, { once: true });
    };
    const fetchBook = () => {
      book.dataset.state = 'loading';
      loadWatch.observe({ type: 'resource' });
      const s = document.createElement('script');
      s.src = bookBase + 'flutter_bootstrap.js';
      s.async = true;
      s.onerror = () => giveUp(`${s.src} did not load`);
      document.body.append(s);
      stillLoading();
    };
    const io = new IntersectionObserver((entries) => {
      if (entries.some((e) => e.isIntersecting)) { io.disconnect(); start(); }
    }, { rootMargin: '800px 0px' });
    io.observe(book);
  }

  // Reads the book's pages out of the article: each direct child <section>
  // is a page, of the kind its data-kind names (site/README.md describes the
  // markup each kind reads). Markup the book can't draw is an error.
  function readPages(sections) {
    if (!sections.length) throw new Error('#book-source has no pages');
    const text = (el) => (el ? el.textContent.replace(/\s+/g, ' ').trim() : '');
    // A paragraph's text as runs, bold where it's <strong>. Links are left
    // out: the book shows them on rows of their own.
    const runs = (el) => {
      const out = [];
      el.childNodes.forEach((n) => {
        if (n.nodeType === 1 && n.matches('a')) return;
        const t = n.textContent.replace(/\s+/g, ' ');
        if (!t) return;
        const b = n.nodeType === 1 && n.matches('strong, b');
        const last = out[out.length - 1];
        if (last && last.b === b) last.t += t; else out.push({ t, b });
      });
      // A space at the end of a run would be lost (the notebook measures each
      // run without its trailing space), so it moves to the start of the next.
      for (let i = 0; i < out.length - 1; i++) {
        if (/ $/.test(out[i].t)) {
          out[i].t = out[i].t.replace(/ +$/, '');
          if (!/^ /.test(out[i + 1].t)) out[i + 1].t = ' ' + out[i + 1].t;
        }
      }
      if (out.length) {
        out[0].t = out[0].t.trimStart();
        out[out.length - 1].t = out[out.length - 1].t.trimEnd();
      }
      return out.filter((r) => r.t);
    };
    const link = (a) => ({ label: text(a), href: a.getAttribute('href') });
    // The running head: the title of the last page that starts a chapter.
    let head = '';
    return sections.map((s, i) => {
      const fail = (why) => { throw new Error(`page ${i}${s.id ? ` (#${s.id})` : ''}: ${why}`); };
      const kind = s.dataset.kind;
      if ((kind === 'cover') !== (i === 0)) fail('the first page, and only the first, is the cover');
      if (kind === 'cover') {
        const icon = s.querySelector(':scope > img');
        if (!icon) fail("the cover needs the app's icon, an <img>");
        return {
          kind,
          title: text(s.querySelector(':scope > h1')),
          tagline: text(s.querySelector(':scope > p')),
          icon: icon.getAttribute('src'),
        };
      }
      const title = text(s.querySelector(':scope > h2'));
      if (s.dataset.chapter || s.dataset.tab) head = title;
      if (kind === 'photo') {
        const img = s.querySelector(':scope > figure > img');
        const width = Number(img?.getAttribute('width'));
        const height = Number(img?.getAttribute('height'));
        if (!(width > 0 && height > 0)) fail('a photo needs a <figure> with an <img> that has a width and height');
        return {
          kind,
          head,
          src: img.getAttribute('src'),
          aspect: width / height,
          caption: text(s.querySelector(':scope > figure > figcaption')),
        };
      }
      if (kind !== 'text') fail(`unknown data-kind "${kind}"`);
      return {
        kind,
        head,
        chapter: s.dataset.chapter || '',
        title,
        paras: [...s.querySelectorAll(':scope > p:not(.note)')].map(runs),
        bullets: [...s.querySelectorAll(':scope > ul > li')].map(runs),
        questions: [...s.querySelectorAll(':scope > dl > dt')].map((dt) => {
          const dd = dt.nextElementSibling;
          if (dd?.tagName !== 'DD') fail(`the question "${text(dt)}" needs its answer, a <dd>`);
          return { question: text(dt), answer: runs(dd), links: [...dd.querySelectorAll('a')].map(link) };
        }),
        entries: [...s.querySelectorAll(':scope > ol a')].map((a) => {
          const id = /^#(.+)$/.exec(a.getAttribute('href') ?? '')?.[1];
          const page = id ? sections.findIndex((t) => t.id === id) : -1;
          if (page < 0) fail(`the contents entry "${text(a)}" links to no page`);
          return { label: text(a), page };
        }),
        links: [...s.querySelectorAll(':scope > a')].map(link),
        note: text(s.querySelector(':scope > p.note')),
      };
    });
  }
})();
