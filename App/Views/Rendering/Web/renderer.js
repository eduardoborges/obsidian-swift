"use strict";

// The app's offscreen web view loads this page once and calls renderMath and renderMermaid for every formula and
// diagram. Both return plain objects, which WKWebView hands to Swift as dictionaries.

// The TeX packages and macros Obsidian loads, so a formula renders here as it does there.
const texPackages = [
  "action", "amscd", "bbox", "boldsymbol", "braket", "bussproofs", "cancel", "cases", "centernot", "color",
  "colortbl", "empheq", "enclose", "extpfeil", "gensymb", "html", "mathtools", "mhchem", "noerrors", "tagformat",
  "textcomp", "unicode", "upgreek", "verb",
];

window.MathJax = {
  loader: {
    load: texPackages.map((name) => "[tex]/" + name),
    // MathJax looks for fonts and extensions on a CDN unless told otherwise.
    paths: {
      fonts: "[mathjax]",
      "mathjax-mhchem-extension": "[mathjax]/mhchem-font-extension",
    },
  },
  tex: {
    packages: { "[+]": texPackages },
    macros: { RequirePackage: ["\\require{#1}", 1], usepackage: ["\\require{#1}", 1] },
    inlineMath: [],
    displayMath: [],
    processEscapes: false,
    processEnvironments: false,
    processRefs: false,
  },
  // Every glyph as its own path, so each SVG stands alone, and one SVG per formula: MathJax 4 splits inline math
  // into pieces a browser could wrap. The font has to be named for mhchem's arrows, which come in a font
  // extension that looks for MathJax's default font otherwise.
  svg: { font: "mathjax-tex", fontExtensions: ["mathjax-mhchem"], fontCache: "none", linebreaks: { inline: false } },
  startup: { typeset: false },
  options: {
    enableMenu: false,
    enableEnrichment: false,
    enableExplorer: false,
    enableSpeech: false,
    enableBraille: false,
    enableAssistiveMml: false,
  },
};

// One render at a time: Mermaid keeps its configuration in a global, and MathJax shares one document.
let queue = Promise.resolve();
function serially(task) {
  const result = queue.then(task, task);
  queue = result.catch(() => {});
  return result;
}

// tex2svgPromise never settles in a web view outside a window, so this retries the synchronous call the way
// MathJax does when a formula needs an extension that isn't loaded yet, as with \require.
async function texToSVG(tex, options) {
  for (let attempt = 0; ; attempt += 1) {
    try {
      return MathJax.tex2svg(tex, options);
    } catch (error) {
      if (!error.retry || attempt >= 8) throw error;
      await error.retry;
    }
  }
}

function errorMessage(error) {
  return String((error && (error.message || error.str)) || error || "Unknown error").trim();
}

// The document's options come from MathJax's defaults, which add speech and semantic markup no picture needs.
const mathReady = new Promise((resolve) => window.addEventListener("load", resolve)).then(() => MathJax.startup.promise).then(() => {
  Object.assign(MathJax.startup.document.options, { enableMenu: false, enableEnrichment: false, enableExplorer: false, enableSpeech: false, enableBraille: false });
});

// TeX to SVG at `fontSize` points. Returns the SVG with its size in points and how far it reaches below the
// baseline, or the error MathJax reports. With noerrors, a formula that doesn't parse still draws its source.
window.renderMath = (tex, display, fontSize, color) => serially(async () => {
  try {
    await mathReady;
    const node = await texToSVG(tex, { display, em: fontSize, ex: fontSize / 2, containerWidth: 1000 * fontSize });
    const svg = node.querySelector("svg");
    if (!svg) return { error: "MathJax drew nothing" };
    const box = svg.getAttribute("viewBox").split(/\s+/).map(Number);
    // The viewBox counts thousandths of an em, with the baseline at y = 0.
    const scale = fontSize / 1000;
    const width = box[2] * scale;
    const height = box[3] * scale;
    const depth = Math.max(0, (box[1] + box[3]) * scale);
    svg.setAttribute("width", width + "pt");
    svg.setAttribute("height", height + "pt");
    svg.removeAttribute("style");
    const failure = node.querySelector("[data-mjx-error]");
    const source = new XMLSerializer().serializeToString(svg).replaceAll("currentColor", color);
    return { svg: source, width, height, depth, error: failure ? failure.getAttribute("data-mjx-error") : null };
  } catch (error) {
    return { error: errorMessage(error) };
  } finally {
    // TeX keeps labels and equation numbers from one formula to the next, and the same formula comes back at
    // another size or appearance, where its \label would then count as defined twice.
    MathJax.texReset?.();
    MathJax.startup.document?.clear();
  }
});

let diagramCount = 0;

// Mermaid source to a PNG at `scale` pixels a point, with the size in points and where the nodes marked
// `internal-link` are, by their text. CoreGraphics' SVG reader leaves out arrowheads and CSS that diagrams use,
// so WebKit draws the picture here.
window.renderMermaid = (source, dark, scale) => serially(async () => {
  const stage = document.getElementById("stage");
  try {
    mermaid.initialize({
      startOnLoad: false,
      securityLevel: "strict",
      theme: dark ? "dark" : "default",
      fontFamily: "system-ui, -apple-system, sans-serif",
      // Labels as SVG text: HTML labels sit in foreignObject, which a canvas won't take.
      htmlLabels: false,
      flowchart: { htmlLabels: false, useMaxWidth: false },
      sequence: { useMaxWidth: false },
      er: { useMaxWidth: false },
      class: { htmlLabels: false, useMaxWidth: false },
      state: { useMaxWidth: false },
      gantt: { useMaxWidth: false },
      journey: { useMaxWidth: false },
      pie: { useMaxWidth: false },
      mindmap: { useMaxWidth: false },
      timeline: { useMaxWidth: false },
    });
    diagramCount += 1;
    const { svg } = await mermaid.render("diagram" + diagramCount, source);
    stage.innerHTML = svg;
    const element = stage.querySelector("svg");
    const box = element.viewBox.baseVal;
    const width = box && box.width ? box.width : element.getBBox().width;
    const height = box && box.height ? box.height : element.getBBox().height;
    element.setAttribute("width", width);
    element.setAttribute("height", height);
    element.style.maxWidth = "none";

    const origin = element.getBoundingClientRect();
    const links = [...element.querySelectorAll(".internal-link")].map((node) => {
      const rect = node.getBoundingClientRect();
      const lines = [...node.querySelectorAll("text")].map((text) => {
        const rows = [...text.querySelectorAll("tspan.text-outer-tspan")];
        return rows.length ? rows.map((row) => row.textContent.trim()).join(" ") : text.textContent.trim();
      });
      return {
        target: lines.join(" ").replace(/\s+/g, " ").trim(),
        x: rect.left - origin.left, y: rect.top - origin.top, width: rect.width, height: rect.height,
      };
    }).filter((link) => link.target);

    const image = new Image();
    image.src = "data:image/svg+xml;charset=utf-8," + encodeURIComponent(new XMLSerializer().serializeToString(element));
    await image.decode();
    const canvas = document.createElement("canvas");
    canvas.width = Math.ceil(width * scale);
    canvas.height = Math.ceil(height * scale);
    canvas.getContext("2d").drawImage(image, 0, 0, canvas.width, canvas.height);
    return { png: canvas.toDataURL("image/png"), width, height, links };
  } catch (error) {
    return { error: errorMessage(error) };
  } finally {
    stage.replaceChildren();
    // A failed render leaves its error drawing behind.
    document.querySelectorAll("body > [id^='ddiagram'], body > [id^='diagram']").forEach((node) => node.remove());
  }
});
