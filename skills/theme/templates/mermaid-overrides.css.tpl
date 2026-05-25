/* Mermaid overrides — beat mmdc's embedded #my-svg !important rules by
   prepending section/body to push specificity to (1,0,3) > mmdc's (1,0,1),
   then doubling with !important so even inline fill= attrs lose.
   `section` covers Marp decks; `body` covers pandoc reports + general HTML. */

/* Flowchart nodes — shape fills + strokes */
section svg#my-svg .node rect,
section svg#my-svg .node polygon,
section svg#my-svg .node circle,
section svg#my-svg .node ellipse,
section svg#my-svg .node path,
body svg#my-svg .node rect,
body svg#my-svg .node polygon,
body svg#my-svg .node circle,
body svg#my-svg .node ellipse,
body svg#my-svg .node path {
  fill: var(--theme-bg) !important;
  stroke: var(--theme-fg) !important;
  stroke-width: 1.5px !important;
}

/* Node text */
section svg#my-svg .nodeLabel,
section svg#my-svg .node text,
section svg#my-svg .node .label,
section svg#my-svg text,
body svg#my-svg .nodeLabel,
body svg#my-svg .node text,
body svg#my-svg .node .label,
body svg#my-svg text {
  fill: var(--theme-fg) !important;
  color: var(--theme-fg) !important;
}

/* Mermaid renders flowchart/class/state/ER/mindmap/requirement/block node
   AND edge labels as `<foreignObject><div class="labelBkg"><span
   class="nodeLabel|edgeLabel"><p>Text</p></span></div></foreignObject>`.
   Two problems to beat:
   1) `#my-svg p { color: #333 }` outranks the span's inherited color, so
      label text stays dark on dark deck bg until we recolor `<p>` directly.
   2) Mermaid paints both `div.labelBkg` and the inner `<p>` with a light
      grey background (#e8e8e8 at 0.5 / 0.8 opacity) intended for light
      themes — on a dark deck this draws light boxes behind every edge
      label, hiding the (now light) text. Flatten both to transparent so the
      labels read against the deck bg. */
section svg#my-svg foreignObject p,
body svg#my-svg foreignObject p {
  color: var(--theme-fg) !important;
  background-color: transparent !important;
}
section svg#my-svg .labelBkg,
body svg#my-svg .labelBkg {
  background-color: transparent !important;
}

/* Edges + arrowheads */
section svg#my-svg .edgePath path,
section svg#my-svg .flowchart-link,
section svg#my-svg .marker,
section svg#my-svg marker path,
section svg#my-svg .arrowheadPath,
body svg#my-svg .edgePath path,
body svg#my-svg .flowchart-link,
body svg#my-svg .marker,
body svg#my-svg marker path,
body svg#my-svg .arrowheadPath {
  stroke: var(--theme-accent) !important;
  fill: var(--theme-accent) !important;
}

/* Edge labels — keep background readable against deck */
section svg#my-svg .edgeLabel rect,
section svg#my-svg .edgeLabel,
body svg#my-svg .edgeLabel rect,
body svg#my-svg .edgeLabel {
  background: var(--theme-bg) !important;
  fill: var(--theme-bg) !important;
}

/* Cluster (subgraph) backgrounds */
section svg#my-svg .cluster rect,
body svg#my-svg .cluster rect {
  fill: var(--theme-code-bg) !important;
  stroke: var(--theme-muted) !important;
}

/* Sequence diagrams — actor rectangles use inline fill=, beaten via !important */
section svg#my-svg rect.actor,
section svg#my-svg .labelBox,
body svg#my-svg rect.actor,
body svg#my-svg .labelBox {
  fill: var(--theme-bg) !important;
  stroke: var(--theme-fg) !important;
}
section svg#my-svg .actor-line,
body svg#my-svg .actor-line {
  stroke: var(--theme-fg) !important;
}
section svg#my-svg line.messageLine0,
section svg#my-svg line.messageLine1,
section svg#my-svg path.messageLine0,
section svg#my-svg path.messageLine1,
body svg#my-svg line.messageLine0,
body svg#my-svg line.messageLine1,
body svg#my-svg path.messageLine0,
body svg#my-svg path.messageLine1 {
  stroke: var(--theme-accent) !important;
}
/* Actor label text — mmdc emits `<text class="actor actor-box">` whose
   `<tspan>` children get an explicit `text.actor>tspan { fill: black }` rule.
   Without targeting tspan directly we'd inherit theme-fg on <text> but the
   tspan rule wins. Specificity: section svg#my-svg text.actor tspan (1,1,3)
   beats mmdc's text.actor>tspan (1,1,2). */
section svg#my-svg text.actor,
section svg#my-svg text.actor tspan,
section svg#my-svg .messageText,
section svg#my-svg .messageText tspan,
section svg#my-svg .loopText,
section svg#my-svg .loopText tspan,
section svg#my-svg .noteText,
section svg#my-svg .noteText tspan,
section svg#my-svg .labelText,
section svg#my-svg .labelText tspan,
section svg#my-svg .sequenceNumber,
body svg#my-svg text.actor,
body svg#my-svg text.actor tspan,
body svg#my-svg .messageText,
body svg#my-svg .messageText tspan,
body svg#my-svg .loopText,
body svg#my-svg .loopText tspan,
body svg#my-svg .noteText,
body svg#my-svg .noteText tspan,
body svg#my-svg .labelText,
body svg#my-svg .labelText tspan,
body svg#my-svg .sequenceNumber {
  fill: var(--theme-fg) !important;
  stroke: none !important;
}
/* Sequence notes — mmdc paints these `#fff5ad` (yellow), painfully visible
   on a dark theme. Beat .note (1,1,1) with our (1,1,3). Also covers the
   data-look="neo" variant. */
section svg#my-svg .note,
section svg#my-svg rect.note,
body svg#my-svg .note,
body svg#my-svg rect.note {
  fill: var(--theme-code-bg) !important;
  stroke: var(--theme-accent) !important;
}
/* Activation rectangles (self-call bars) — mmdc paints them #f4f4f4 */
section svg#my-svg .activation0,
section svg#my-svg .activation1,
section svg#my-svg .activation2,
body svg#my-svg .activation0,
body svg#my-svg .activation1,
body svg#my-svg .activation2 {
  fill: var(--theme-muted) !important;
  stroke: var(--theme-fg) !important;
}
/* Loop boundary lines */
section svg#my-svg .loopLine,
body svg#my-svg .loopLine {
  stroke: var(--theme-accent) !important;
  fill: none !important;
}
/* Arrow + cross heads (mermaid suffixes the marker id with -arrowhead /
   -crosshead per diagram instance, so we use attr-ends-with). */
section svg#my-svg [id$="-arrowhead"] path,
section svg#my-svg [id$="-crosshead"] path,
body svg#my-svg [id$="-arrowhead"] path,
body svg#my-svg [id$="-crosshead"] path {
  fill: var(--theme-accent) !important;
  stroke: var(--theme-accent) !important;
}

/* Mindmap / timeline rotating sections.
   mmdc emits two class shapes: .section-N (timeline) and .section--N (mindmap).
   Both single-dash and double-dash variants are covered. */
section svg#my-svg .section-0 rect, section svg#my-svg .section-0 circle, section svg#my-svg .section-0 path,
section svg#my-svg .section--1 rect, section svg#my-svg .section--1 circle, section svg#my-svg .section--1 path,
body svg#my-svg .section-0 rect, body svg#my-svg .section-0 circle, body svg#my-svg .section-0 path,
body svg#my-svg .section--1 rect, body svg#my-svg .section--1 circle, body svg#my-svg .section--1 path {
  fill: var(--mermaid-section-1) !important;
}
section svg#my-svg .section-1 rect, section svg#my-svg .section-1 circle, section svg#my-svg .section-1 path,
section svg#my-svg .section--2 rect, section svg#my-svg .section--2 circle, section svg#my-svg .section--2 path,
body svg#my-svg .section-1 rect, body svg#my-svg .section-1 circle, body svg#my-svg .section-1 path,
body svg#my-svg .section--2 rect, body svg#my-svg .section--2 circle, body svg#my-svg .section--2 path {
  fill: var(--mermaid-section-2) !important;
}
section svg#my-svg .section-2 rect, section svg#my-svg .section-2 circle, section svg#my-svg .section-2 path,
section svg#my-svg .section--3 rect, section svg#my-svg .section--3 circle, section svg#my-svg .section--3 path,
body svg#my-svg .section-2 rect, body svg#my-svg .section-2 circle, body svg#my-svg .section-2 path,
body svg#my-svg .section--3 rect, body svg#my-svg .section--3 circle, body svg#my-svg .section--3 path {
  fill: var(--mermaid-section-3) !important;
}
section svg#my-svg .section-3 rect, section svg#my-svg .section-3 circle, section svg#my-svg .section-3 path,
section svg#my-svg .section--4 rect, section svg#my-svg .section--4 circle, section svg#my-svg .section--4 path,
body svg#my-svg .section-3 rect, body svg#my-svg .section-3 circle, body svg#my-svg .section-3 path,
body svg#my-svg .section--4 rect, body svg#my-svg .section--4 circle, body svg#my-svg .section--4 path {
  fill: var(--mermaid-section-4) !important;
}

/* Mindmap root + node text */
section svg#my-svg .mindmap-node text,
section svg#my-svg .timeline-node text,
body svg#my-svg .mindmap-node text,
body svg#my-svg .timeline-node text {
  fill: var(--theme-fg) !important;
}

/* Mindmap branch edges — mmdc emits `<path class="edge section-edge-N edge-depth-M">`
   with default hueRotate-derived strokes (yellow/lime/pink) that vanish on light
   theme backgrounds. Map each section-edge-N to the matching theme palette slot
   so branches stay visually distinct AND visible cross-theme. Bump stroke-width
   so the lines read at slide-deck zoom. */
section svg#my-svg .edge.section-edge-0,
body svg#my-svg .edge.section-edge-0 {
  stroke: var(--mermaid-section-1) !important;
}
section svg#my-svg .edge.section-edge-1,
body svg#my-svg .edge.section-edge-1 {
  stroke: var(--mermaid-section-2) !important;
}
section svg#my-svg .edge.section-edge-2,
body svg#my-svg .edge.section-edge-2 {
  stroke: var(--mermaid-section-3) !important;
}
section svg#my-svg .edge.section-edge-3,
body svg#my-svg .edge.section-edge-3 {
  stroke: var(--mermaid-section-4) !important;
}
section svg#my-svg .edge.section-edge-4,
body svg#my-svg .edge.section-edge-4 {
  stroke: var(--mermaid-section-1) !important;
}
section svg#my-svg .edge[class*="section-edge-"],
body svg#my-svg .edge[class*="section-edge-"] {
  stroke-width: 2.5px !important;
  fill: none !important;
}

/* Timeline diagrams — mmdc paints the main axis line and the dotted
   event-to-axis connectors with inline `stroke="black"`, which vanishes on
   dark theme backgrounds. Also the per-section underline (`.node-line-N`)
   inherits no rule and renders as the default browser stroke. Force all
   three to theme-fg so they read on every palette. */
section svg#my-svg g.lineWrapper line,
section svg#my-svg g.eventWrapper line,
section svg#my-svg line[class*="node-line"],
body svg#my-svg g.lineWrapper line,
body svg#my-svg g.eventWrapper line,
body svg#my-svg line[class*="node-line"] {
  stroke: var(--theme-fg) !important;
}

/* Timeline event-to-axis connectors carry inline `stroke-width="2"` and a
   `marker-end` arrowhead. The marker defaults to markerUnits="strokeWidth",
   so its 6×4-unit triangle scales by stroke-width — at 2, the head shrinks
   to ~6–8 px at deck zoom and effectively disappears. Bump only the dashed
   connectors (matched via `[stroke-dasharray]`) so the solid axis line,
   which already paints stroke-width="4", is untouched. */
section svg#my-svg g.lineWrapper line[stroke-dasharray],
body svg#my-svg g.lineWrapper line[stroke-dasharray] {
  stroke-width: 4 !important;
}

/* Timeline section / period card backgrounds */
section svg#my-svg .node-bkg,
body svg#my-svg .node-bkg {
  fill: var(--theme-code-bg) !important;
  stroke: var(--theme-fg) !important;
}

/* Sankey flow links — mmdc renders each link as `<path>` with an inline
   `stroke="url(#linearGradient-N)"` and `stroke-opacity="0.5"`. The gradient
   stops use the default categorical palette (mid-saturation #4e79a7 blue,
   #f28e2c orange, etc.); at 50% opacity over a dark deck bg every flow
   collapses to ~25% intensity and visually disappears. Push opacity to full
   so the existing per-flow colors paint at their intended saturation.
   Selectors hit the path children of `<g class="links">`, the only `links`
   parent mermaid emits in the sankey layout. */
section svg#my-svg g.links path,
body svg#my-svg g.links path {
  stroke-opacity: 1 !important;
}

/* Quadrant chart — mmdc emits four `<g class="quadrant"><rect fill="…"/></g>`
   children with hand-picked light fills (#ECECFF → #FBFBFF). The deck rule
   above already paints `text` light, so light text lands on near-white rects
   and disappears. Repaint the four quadrant rects with the theme code-bg
   tone so the (already light) labels and data-point markers read. Also
   recolor the data-point circles, which mmdc renders with a broken
   `hsl(240, 100%, NaN%)` fill that resolves to default black and vanishes on
   dark deck bg. */
section svg#my-svg g.quadrants g.quadrant > rect,
body svg#my-svg g.quadrants g.quadrant > rect {
  fill: var(--theme-code-bg) !important;
}
section svg#my-svg g.data-points g.data-point circle,
body svg#my-svg g.data-points g.data-point circle {
  fill: var(--theme-accent) !important;
  stroke: var(--theme-accent) !important;
}

/* Gantt section row backgrounds — mmdc cycles through a hard-coded palette
   (purple-tint → white → bright-yellow → …) per section, none of which fit
   a dark deck. Flatten all to the theme code-bg slot so every section row
   uses the same subdued backdrop and the task bars/labels (already themed)
   stay readable. */
section svg#my-svg rect.section,
body svg#my-svg rect.section {
  fill: var(--theme-code-bg) !important;
}
