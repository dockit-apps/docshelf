import Foundation

/// CSS + script injected into every doc page (in an isolated content world, so it runs even
/// when a docset disables page JavaScript). It refines the docset's own design rather than
/// replacing it: typography, code blocks, smooth anchor jumps and an outline feed. Colors stay original.
enum ReaderStyle {
    struct Options: Codable {
        var enhanced: Bool
        /// Hide rustdoc's left sidebar (DocShelf has its own search and outline).
        var hideRustdocSidebar: Bool
    }

    /// Gentle refinements that keep each docset's own fonts, colors and layout.
    static let enhancedCSS = """
    html {
      -webkit-font-smoothing: antialiased;
      text-rendering: optimizeLegibility;
      font-kerning: normal;
      scroll-behavior: smooth;
      scroll-padding-top: 24px;
      -webkit-text-size-adjust: 100%;
    }
    ::selection { background: rgba(10, 132, 255, 0.26); }
    pre, code, kbd, samp, tt {
      font-family: "CaskaydiaCove Nerd Font Mono", ui-monospace, "SF Mono", Menlo, monospace !important;
      font-variant-ligatures: none;
    }
    pre { border-radius: 10px !important; overflow: auto; tab-size: 4; }
    :not(pre) > code { border-radius: 5px; }
    kbd {
      display: inline-block;
      padding: 0 0.4em;
      border-radius: 5px;
      border: 1px solid rgba(127, 127, 127, 0.35);
      box-shadow: inset 0 -1px 0 rgba(127, 127, 127, 0.35);
      font-size: 0.88em;
      line-height: 1.5;
    }
    img, video { max-width: 100%; height: auto; }
    a { text-underline-offset: 0.18em; text-decoration-thickness: from-font; transition: color 0.15s ease, opacity 0.15s ease; }
    blockquote { border-radius: 0 8px 8px 0; }
    hr { border: none; border-top: 1px solid rgba(127, 127, 127, 0.25); }
    h1, h2, h3, h4, h5, h6 { scroll-margin-top: 24px; }
    """

    /// Always on for rustdoc pages: Kapeli's Rust docset forces `body { background: white !important }`,
    /// which breaks rustdoc's own dark theme (light text on white). Restore rustdoc's background.
    static let rustdocBackgroundFixCSS = """
    body.rustdoc { background-color: var(--main-background-color) !important; }
    """

    /// Same Kapeli override in mdBook pages (e.g. The Rust Book): restore mdBook's own `--bg`.
    static let mdbookBackgroundFixCSS = """
    html body { background-color: var(--bg) !important; }
    """

    /// Rustdoc pages only (`body.rustdoc`): drop the left sidebar and its resize handle.
    static let rustdocNoSidebarCSS = """
    body.rustdoc nav.sidebar, body.rustdoc .sidebar-resizer { display: none !important; }
    body.rustdoc { --desktop-sidebar-width: 0px !important; }
    """

    /// Always on: DocShelf's copy button on code blocks. Docs' own copy buttons (and mdBook's
    /// playground buttons, which need the internet) are hidden so every docset behaves the same.
    static let copyCSS = """
    pre[data-ds-copy] { position: relative; }
    pre.ds-copying .ds-copy, pre.ds-copying .buttons, pre.ds-copying .button-holder,
    pre.ds-copying .line-numbers, pre.ds-copying .linenos, pre.ds-copying .lineno,
    pre.ds-copying .line-number, pre.ds-copying [class*="line-numbers"], pre.ds-copying .gutter { display: none !important; }
    .ds-copy {
      position: absolute; top: 8px; right: 8px; z-index: 5;
      display: inline-flex; align-items: center; gap: 5px;
      height: 26px; min-width: 26px; padding: 0 7px; box-sizing: border-box;
      border-radius: 7px; border: 1px solid rgba(127, 127, 127, 0.35);
      background: rgba(127, 127, 127, 0.18); color: inherit; opacity: 0;
      font: 500 11px/1 -apple-system, system-ui, sans-serif; cursor: pointer;
      transition: opacity 0.15s ease, background-color 0.15s ease;
      -webkit-backdrop-filter: blur(6px); backdrop-filter: blur(6px);
    }
    pre[data-ds-copy]:hover .ds-copy, .ds-copy:focus-visible, .ds-copy.ds-copied { opacity: 1; }
    .ds-copy:hover { background: rgba(127, 127, 127, 0.3); }
    .ds-copy svg { width: 14px; height: 14px; flex: none; }
    .ds-copy .ds-copy-label { display: none; }
    .ds-copy.ds-copied .ds-copy-label { display: inline; }
    .clip-button, pre > .buttons, .example-wrap .button-holder, .example-wrap .copy-button,
    button.copybtn, .copy-to-clipboard-button, clipboard-copy, .code-copy-button,
    [class*="copyButton"], [class*="CopyButton"], .highlight .copy, .copy-code-button { display: none !important; }
    """

    /// Always on: highlights the symbol you jumped to from search.
    static let flashCSS = """
    .ds-flash {
      animation: ds-flash 2.2s cubic-bezier(0.2, 0.7, 0.2, 1);
      border-radius: 5px;
    }
    @keyframes ds-flash {
      0%, 25% { background-color: rgba(255, 196, 0, 0.32); box-shadow: 0 0 0 5px rgba(255, 196, 0, 0.32); }
      100% { background-color: transparent; box-shadow: 0 0 0 5px transparent; }
    }
    """

    static func script(options: Options) -> String {
        let css: [String: String] = [
            "enhanced": enhancedCSS, "flash": flashCSS, "copy": copyCSS,
            "rustdoc": rustdocNoSidebarCSS, "rustdocFix": rustdocBackgroundFixCSS,
            "mdbookFix": mdbookBackgroundFixCSS,
        ]
        let cssJSON = (try? JSONSerialization.data(withJSONObject: css)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        let optionsJSON = (try? JSONEncoder().encode(options)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        return """
        (() => {
          if (window.__docshelf) { window.__docshelf.apply(\(optionsJSON)); return; }
          const CSS = \(cssJSON);
          const opts = \(optionsJSON);
          const post = (m) => { try { window.webkit.messageHandlers.docshelf.postMessage(m); } catch (e) {} };

          function pageIsLight() {
            const luminanceOf = (el) => {
              const m = getComputedStyle(el).backgroundColor.match(/[\\d.]+/g);
              if (!m) return null;
              const [r, g, b, a = 1] = m.map(Number);
              return a < 0.1 ? null : 0.299 * r + 0.587 * g + 0.114 * b;
            };
            // What's actually on screen: walk up from a few points to the first opaque background.
            const behind = (x, y) => {
              for (let el = document.elementFromPoint(innerWidth * x, innerHeight * y); el; el = el.parentElement) {
                const l = luminanceOf(el);
                if (l !== null) return l;
              }
              return null;
            };
            const votes = [[0.5, 0.5], [0.5, 0.25], [0.3, 0.7], [0.7, 0.7], [0.5, 0.9]]
              .map(([x, y]) => behind(x, y)).filter((l) => l !== null);
            if (votes.length) return votes.filter((l) => l > 140).length >= votes.length / 2;
            const fallback = (document.body && luminanceOf(document.body)) ?? luminanceOf(document.documentElement);
            return fallback === null ? true : fallback > 140;
          }

          // Docs always keep their original colors; this only layers typography and small fixes on top.
          function apply(next) {
            if (next) {
              opts.enhanced = !!next.enhanced;
              opts.hideRustdocSidebar = !!next.hideRustdocSidebar;
            }
            const root = document.documentElement;
            let style = document.getElementById('docshelf-style');
            if (!style) {
              style = document.createElement('style');
              style.id = 'docshelf-style';
              (document.head || root).appendChild(style);
            }
            const isRustdoc = !!document.querySelector('body.rustdoc, meta[name="rustdoc-vars"]');
            const isMdbook = !isRustdoc && !!document.querySelector('#mdbook-menu-bar, #menu-bar, .menu-bar')
              && getComputedStyle(root).getPropertyValue('--bg').trim() !== '';
            style.textContent = CSS.flash + CSS.copy + (opts.enhanced ? CSS.enhanced : '')
              + (opts.hideRustdocSidebar ? CSS.rustdoc : '')
              + (isRustdoc ? CSS.rustdocFix : '') + (isMdbook ? CSS.mdbookFix : '');
            post({ type: 'theme', dark: !pageIsLight() });
          }

          let headings = [];
          // Headings of the page content only: skip navigation, sidebars and fixed/sticky panels
          // (rustdoc's sidebar has its own "Sections"/"Crate Items" headings).
          function isContentHeading(h) {
            if (h.offsetParent === null || !h.textContent.trim()) return false;
            if (h.closest('nav, aside, header, footer, [role="navigation"], .sidebar, .sidebar-elems, #sidebar, .toc, #toc')) return false;
            for (let el = h; el && el !== document.body; el = el.parentElement) {
              const position = getComputedStyle(el).position;
              if (position === 'fixed' || position === 'sticky') return false;
            }
            return true;
          }
          // Visible label: without anchor links, buttons and "§"/"¶"/"#" marks.
          function headingText(h) {
            const clone = h.cloneNode(true);
            clone.querySelectorAll('button, .anchor, a.doc-anchor, .headerlink, .hash-link, .sr-only, .visually-hidden, .copy-path, rustdoc-toolbar').forEach((el) => el.remove());
            let text = clone.textContent.replace(/\\s+/g, ' ').replace(/^[\\s§¶#]+|[\\s§¶#]+$/g, '').trim();
            // rustdoc code headings are full signatures; keep just the name.
            if (h.classList.contains('code-header') || h.querySelector('.code-header')) {
              const fn = text.match(/\\bfn\\s+([A-Za-z0-9_]+)/);
              if (fn) return fn[1] + '()';
              const member = text.match(/\\b(type|const)\\s+([A-Za-z0-9_]+)/);
              if (member && !text.startsWith('impl')) return member[1] + ' ' + member[2];
              text = text.replace(/where\\s.*$/, '').trim();
            }
            return text.length > 80 ? text.slice(0, 79) + '…' : text;
          }
          function outline() {
            document.querySelectorAll('[data-ds-outline]').forEach((h) => h.removeAttribute('data-ds-outline'));
            headings = [...document.querySelectorAll('h1, h2, h3, h4')].filter(isContentHeading);
            headings.forEach((h) => h.setAttribute('data-ds-outline', ''));
            post({
              type: 'outline',
              items: headings.map((h, i) => ({ index: i, level: Number(h.tagName[1]), text: headingText(h) }))
                .filter((item) => item.text.length > 0),
            });
          }

          // Active = the last heading that has scrolled past the top (document order not assumed).
          let active = -2;
          // A heading picked from the outline stays active while it's on screen, even when the
          // page can't scroll it to the top (end of page). Cleared as soon as the user scrolls.
          let pinned = -1;
          ['wheel', 'keydown', 'mousedown', 'touchstart'].forEach((type) =>
            addEventListener(type, () => { pinned = -1; }, { passive: true, capture: true }));
          function spy() {
            if (pinned >= 0 && headings[pinned]) {
              const top = headings[pinned].getBoundingClientRect().top;
              if (top >= -5 && top < innerHeight) {
                if (active !== pinned) { active = pinned; post({ type: 'active', index: pinned }); }
                return;
              }
            }
            let current = -1, best = -Infinity;
            headings.forEach((h, i) => {
              const top = h.getBoundingClientRect().top;
              if (top < 90 && top > best) { best = top; current = i; }
            });
            if (current === -1 && headings.length) current = 0;
            if (current !== active) { active = current; post({ type: 'active', index: current }); }
          }

          // The element that actually scrolls: the window, or an inner container (some doc themes).
          function scrollerOf(el) {
            for (let p = el.parentElement; p && p !== document.body && p !== document.documentElement; p = p.parentElement) {
              const overflow = getComputedStyle(p).overflowY;
              if ((overflow === 'auto' || overflow === 'scroll') && p.scrollHeight > p.clientHeight) return p;
            }
            return null;
          }

          function flashTarget() {
            let hash = location.hash.slice(1);
            if (!hash) return;
            try { hash = decodeURIComponent(hash); } catch (e) {}
            let el = document.getElementById(hash) || document.getElementsByName(hash)[0];
            if (!el) return;
            // Dash anchors are often empty <a name>; highlight the thing they label instead.
            for (let i = 0; i < 4 && el && el.getBoundingClientRect().height < 4; i++) {
              el = el.nextElementSibling || el.parentElement;
            }
            if (!el) return;
            el.classList.remove('ds-flash');
            void el.offsetWidth;
            el.classList.add('ds-flash');
            setTimeout(() => el.classList.remove('ds-flash'), 2400);
          }

          // Copy buttons on code blocks. Text goes to the app (clipboard APIs aren't available
          // to local doc pages). Hidden lines (display: none) and line numbers are left out.
          const copyIcon = '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><rect x="9" y="9" width="12" height="12" rx="2"/><path d="M5 15H4a2 2 0 0 1-2-2V4a2 2 0 0 1 2-2h9a2 2 0 0 1 2 2v1"/></svg>';
          const checkIcon = '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.4" stroke-linecap="round" stroke-linejoin="round"><path d="M20 6 9 17l-5-5"/></svg>';
          // The code exactly as displayed: innerText keeps line breaks from block layout (rustdoc's
          // `where` clauses) and skips hidden lines; our button and line numbers are hidden meanwhile.
          function codeText(pre) {
            pre.classList.add('ds-copying');
            const text = pre.innerText;
            pre.classList.remove('ds-copying');
            return text.replace(/\\n+$/, '');
          }
          function addCopyButtons() {
            document.querySelectorAll('pre').forEach((pre) => {
              if (pre.hasAttribute('data-ds-copy') || pre.closest('pre') !== pre || !pre.textContent.trim()) return;
              pre.setAttribute('data-ds-copy', '');
              const button = document.createElement('button');
              button.type = 'button';
              button.className = 'ds-copy';
              button.title = 'Copy code';
              button.setAttribute('aria-label', 'Copy code');
              button.innerHTML = copyIcon + '<span class="ds-copy-label">Copied</span>';
              button.addEventListener('click', (event) => {
                event.preventDefault();
                event.stopPropagation();
                post({ type: 'copy', text: codeText(pre) });
                button.classList.add('ds-copied');
                button.innerHTML = checkIcon + '<span class="ds-copy-label">Copied</span>';
                clearTimeout(button.__reset);
                button.__reset = setTimeout(() => {
                  button.classList.remove('ds-copied');
                  button.innerHTML = copyIcon + '<span class="ds-copy-label">Copied</span>';
                }, 1600);
              });
              // Keep the button pinned to the visible corner when the code scrolls sideways.
              pre.addEventListener('scroll', () => {
                button.style.transform = 'translateX(' + pre.scrollLeft + 'px)';
              }, { passive: true });
              pre.appendChild(button);
            });
          }

          window.__docshelf = {
            apply,
            scrollTo(i) {
              const h = headings[i];
              if (!h) return;
              const scroller = scrollerOf(h);
              const offset = 16;
              if (scroller) {
                const top = h.getBoundingClientRect().top - scroller.getBoundingClientRect().top + scroller.scrollTop - offset;
                scroller.scrollTo({ top, behavior: 'smooth' });
              } else {
                window.scrollTo({ top: h.getBoundingClientRect().top + window.scrollY - offset, behavior: 'smooth' });
              }
              pinned = i;
              active = i;
              post({ type: 'active', index: i });
            },
          };

          apply();
          const ready = () => { apply(); outline(); spy(); flashTarget(); addCopyButtons(); };
          if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', ready);
          else ready();
          addEventListener('hashchange', flashTarget);
          // Stylesheets and rustdoc's theme script may still be loading at DOMContentLoaded.
          addEventListener('load', () => { apply(); addCopyButtons(); });
          addEventListener('mousedown', () => post({ type: 'focus' }), true);
          let frame = 0;
          addEventListener('scroll', () => {
            if (frame) return;
            frame = requestAnimationFrame(() => { frame = 0; spy(); });
          }, { passive: true, capture: true });
        })();
        """
    }
}
