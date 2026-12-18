# Interactive pages

Use Library → Pages → Try interactive pages to try all five examples offline. For a creation, ask in a Work chat for an interactive HTML page. The viewer provides these globals when referenced by inline or inlined workspace scripts.

- `Keel.chart(canvas, labels, values, type='bar')` and `Keel.plot(canvas, fn, min=-6, max=6)` return a Chart.js instance. Use a finite interval. The plot samples 401 points and does not detect discontinuities.
- `Keel.diagram(element, [['A','B'], ['A','C']])` lays out up to 80 directed edges with Dagre and draws accessible SVG.
- `Keel.physics(canvas, (world, Matter) => {...})` creates a fixed-step 2D world. Call the returned stop() when replacing it.
- `Keel.scene(canvas, threeObject)` fits and lights a nonempty object. Orbit with touch. Call draw() after changes and dispose() when finished. WebGL2 is required. Dispose custom meshes and materials separately.

These libraries are bundled in Keel. Sharing the original HTML source does not include them. No network, native message handlers or CSP exceptions are required. Bundle selection uses literal names and may miss dynamic property construction. Both Library and chat use WebPreviewPage.

Run `npm ci --ignore-scripts && npm run build` here to update resources and notices. No npm dependency is required to build the app. Review the licenses after any upgrade. Run `CHROMIUM=/path/to/chrome npm test` with Swift on PATH. The test compiles WebPreview.swift, runs its output offline with the bundled scripts, changes the examples and checks for external requests. Set PROOF to an existing folder to capture screenshots.

For simple charts, `<keel-chart labels="May,Jun" values="35,80"></keel-chart>` includes accessible sliders. An ordered diagram can use `<keel-flow steps="Start,Check,Finish"></keel-flow>`. The original page contains the starting values. Slider changes are temporary. In a new local Work chat, literal requests such as “Make a bar chart: May 35, Jun 80” and “Draw a diagram: Idea → Prototype → Test” produce pending drafts directly on the phone. For more complex requests the local model writes the page. Verify the result before saving.
