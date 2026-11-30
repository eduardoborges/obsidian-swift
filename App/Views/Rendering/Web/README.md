# Renderer scripts

`renderer.html` is the page the app's offscreen web view loads to draw formulas and Mermaid diagrams (see `WebRenderer.swift`). The scripts it loads are copies of npm packages, kept here so the app works offline.

| File | Package | Version | License |
| --- | --- | --- | --- |
| `mathjax/tex-mml-svg-mathjax-tex.js` | `@mathjax/mathjax-tex-font` | 4.1.3 | Apache-2.0 |
| `mathjax/input/tex/extensions/*.js` | `mathjax` (`input/tex/extensions`) | 4.1.3 | Apache-2.0 |
| `mathjax/mhchem-font-extension/svg.js` | `@mathjax/mathjax-mhchem-font-extension` | 4.1.3 | Apache-2.0 |
| `mermaid/mermaid.min.js` | `mermaid` (`dist/mermaid.min.js`) | 12.4.0 | MIT |

To update one, check the latest version with `npm view <package> version`, copy the same files out of its tarball and keep the three MathJax packages on the same version. Each folder keeps its package's license.
