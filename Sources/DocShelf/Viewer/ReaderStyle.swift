import Foundation

/// CSS + script injected into every doc page (in an isolated content world, so it runs even
/// when a docset disables page JavaScript). It refines the docset's own design rather than
/// replacing it: typography, code blocks, smooth anchor jumps, an outline feed and dark pages.
enum ReaderStyle {
    struct Options: Codable {
        var enhanced: Bool
        /// Recolors light pages to the theme; nil leaves them untouched.
        var map: PageMap?
    }

    /// Maps page white → `paper` and page black → `ink` per channel (sRGB, 0…1).
    /// `inverted` (dark themes) adds a 180° hue turn so colors keep their hue.
    struct PageMap: Codable {
        var paper: [Double]
        var ink: [Double]
        var inverted: Bool

        init(paper: UInt32, ink: UInt32) {
            func rgb(_ hex: UInt32) -> [Double] { [16, 8, 0].map { Double((hex >> UInt32($0)) & 0xFF) / 255 } }
            self.paper = rgb(paper)
            self.ink = rgb(ink)
            func luminance(_ c: [Double]) -> Double { 0.299 * c[0] + 0.587 * c[1] + 0.114 * c[2] }
            inverted = luminance(self.paper) < luminance(self.ink)
        }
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

    /// Theme recoloring via SVG color-matrix filters (built by the script); media is mapped
    /// back through the inverse filter so screenshots and diagrams keep their real colors.
    static let themedCSS = """
    html.ds-themed { filter: url(#ds-page); background: #fff !important; }
    html.ds-themed img, html.ds-themed video, html.ds-themed picture, html.ds-themed canvas,
    html.ds-themed iframe, html.ds-themed embed, html.ds-themed object {
      filter: url(#ds-media);
    }
    """

    static func script(options: Options) -> String {
        let css: [String: String] = ["enhanced": enhancedCSS, "flash": flashCSS, "themed": themedCSS]
        let cssJSON = (try? JSONSerialization.data(withJSONObject: css)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        let optionsJSON = (try? JSONEncoder().encode(options)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        return """
        (() => {
          if (window.__docshelf) { window.__docshelf.apply(\(optionsJSON)); return; }
          const CSS = \(cssJSON);
          const opts = \(optionsJSON);
          const post = (m) => { try { window.webkit.messageHandlers.docshelf.postMessage(m); } catch (e) {} };

          function pageIsLight() {
            const probe = (el) => {
              if (!el) return null;
              const m = getComputedStyle(el).backgroundColor.match(/[\\d.]+/g);
              if (!m) return null;
              const [r, g, b, a = 1] = m.map(Number);
              if (a < 0.1) return null;
              return 0.299 * r + 0.587 * g + 0.114 * b > 140;
            };
            return probe(document.body) ?? probe(document.documentElement) ?? true;
          }

          function filters(map) {
            const fmt = (n) => (Math.round(n * 10000) / 10000).toString();
            const rows = (k, b) => [0, 1, 2].map((i) =>
              [0, 1, 2].map((j) => (i === j ? fmt(k[i]) : '0')).join(' ') + ' 0 ' + fmt(b[i])
            ).join('  ') + '  0 0 0 1 0';
            const k = [0, 1, 2].map((i) => {
              const d = map.paper[i] - map.ink[i];
              return Math.abs(d) < 0.001 ? 0.001 : d;
            });
            const forward = rows(k, map.ink);
            const inverse = rows(k.map((x) => 1 / x), map.ink.map((b, i) => -b / k[i]));
            const hue = map.inverted ? '<feColorMatrix type="hueRotate" values="180"/>' : '';
            return '<svg xmlns="http://www.w3.org/2000/svg" width="0" height="0" aria-hidden="true">' +
              '<filter id="ds-page" color-interpolation-filters="sRGB">' + hue +
              '<feColorMatrix type="matrix" values="' + forward + '"/></filter>' +
              '<filter id="ds-media" color-interpolation-filters="sRGB">' +
              '<feColorMatrix type="matrix" values="' + inverse + '"/>' + hue + '</filter></svg>';
          }

          function apply(next) {
            // Swift omits nil keys, so a missing map means "off".
            if (next) { opts.enhanced = !!next.enhanced; opts.map = next.map || null; }
            const root = document.documentElement;
            let style = document.getElementById('docshelf-style');
            if (!style) {
              style = document.createElement('style');
              style.id = 'docshelf-style';
              (document.head || root).appendChild(style);
            }
            root.classList.remove('ds-themed');
            const themed = !!opts.map && pageIsLight();
            let holder = document.getElementById('docshelf-filters');
            if (themed) {
              if (!holder) {
                holder = document.createElement('div');
                holder.id = 'docshelf-filters';
                holder.style.cssText = 'position:absolute;width:0;height:0;overflow:hidden;pointer-events:none';
                (document.body || root).appendChild(holder);
              }
              holder.innerHTML = filters(opts.map);
            } else if (holder) {
              holder.remove();
            }
            style.textContent = CSS.flash + (opts.enhanced ? CSS.enhanced : '') + (themed ? CSS.themed : '');
            root.classList.toggle('ds-themed', themed);
            post({ type: 'theme', themed: themed, dark: !pageIsLight() });
          }

          let headings = [];
          function outline() {
            headings = [...document.querySelectorAll('h1, h2, h3, h4')]
              .filter((h) => h.offsetParent !== null && h.textContent.trim().length > 0);
            post({
              type: 'outline',
              items: headings.map((h, i) => ({
                index: i,
                level: Number(h.tagName[1]),
                text: h.textContent.replace(/\\s+/g, ' ').replace(/[¶#]\\s*$/, '').trim().slice(0, 140),
              })),
            });
          }

          let active = -2;
          function spy() {
            let current = -1;
            for (let i = 0; i < headings.length; i++) {
              if (headings[i].getBoundingClientRect().top < 90) current = i; else break;
            }
            if (current !== active) { active = current; post({ type: 'active', index: current }); }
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

          window.__docshelf = {
            apply,
            scrollTo(i) {
              const h = headings[i];
              if (h) h.scrollIntoView({ behavior: 'smooth', block: 'start' });
            },
          };

          apply();
          const ready = () => { apply(); outline(); spy(); flashTarget(); };
          if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', ready);
          else ready();
          addEventListener('hashchange', flashTarget);
          let frame = 0;
          addEventListener('scroll', () => {
            if (frame) return;
            frame = requestAnimationFrame(() => { frame = 0; spy(); });
          }, { passive: true, capture: true });
        })();
        """
    }
}
