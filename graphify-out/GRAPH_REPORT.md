# Graph Report - TERRITORIOS_SECTI  (2026-12-01)

## Corpus Check
- 104 files · ~167,857 words
- Verdict: corpus is large enough that graph structure adds value.
- Unclassified: 5 file(s) not represented in the graph (top: (none) 2, .example 1, .xml 1)

## Summary
- 314 nodes · 508 edges · 27 communities (11 shown, 16 thin omitted)
- Extraction: 100% EXTRACTED · 0% INFERRED · 0% AMBIGUOUS
- Token cost: 0 input · 0 output

## Graph Freshness
- Built from commit: `c3d35a10`
- Run `git rev-parse HEAD` and compare to check if the graph is stale.
- Run `graphify update .` after code changes (no API cost).

## Community Hubs (Navigation)
- Hero.jsx
- devDependencies
- App.jsx
- scripts
- dependencies
- leaflet
- Painel Territorial CT&I — SECTI Bahia
- MapMarkersAndPopups.jsx
- enrichAtivosImagesAndCoords.mjs
- DataContext.jsx
- package.json
- notes
- @fontsource-variable/plus-jakarta-sans@^5.3.0
- react
- html2canvas@^1.4.1
- @radix-ui/react-tooltip@^1.4.1
- react-dom@^18.3.1
- react-helmet-async
- react-joyride@^3.2.0
- react-leaflet@^4.2.1
- react-router-dom
- react-to-print@^3.3.0
- recharts@^3.10.1
- topojson-client@^3.1.0
- xlsx@^0.18.5

## God Nodes (most connected - your core abstractions)
1. `AnimatedRoutes()` - 16 edges
2. `run()` - 14 edges
3. `isInsideBahia()` - 10 edges
4. `react` - 10 edges
5. `scripts` - 10 edges
6. `fetchJsonWithStatus()` - 8 edges
7. `lucide-react` - 8 edges
8. `DataContext` - 6 edges
9. `framer-motion` - 6 edges
10. `queryMapillary()` - 5 edges

## Surprising Connections (you probably didn't know these)
- `SideMap()` --calls--> `SuperclusteredMarkers()`  [EXTRACTED]
  src/components/maps/SideMap.jsx → src/components/maps/side/MapMarkersAndPopups.jsx

## Import Cycles
- None detected.

## Communities (27 total, 16 thin omitted)

### Community 0 - "Hero.jsx"
Cohesion: 0.10
Nodes (4): indicadoresEstrategicos, LandingHero(), modulosPlataforma, StatKpiCard()

### Community 1 - "devDependencies"
Cohesion: 0.11
Nodes (19): devDependencies, autoprefixer@^10.4.20, mapshaper@^0.7.49, playwright@^1.62.1, postcss@^8.4.49, sharp@^0.35.3, tailwindcss@^3.4.0, vite@^6.4.3 (+11 more)

### Community 2 - "App.jsx"
Cohesion: 0.07
Nodes (23): AnimatedRoutes(), AppWrapper(), AtivosPage, CadeiaPage, CursosPage, DashboardPainel, generateRandomState(), GlobalScroll() (+15 more)

### Community 3 - "scripts"
Cohesion: 0.20
Nodes (10): scripts, build, dev, generate-json, generate-json:file, optimize-images, preview, simplify-map (+2 more)

### Community 5 - "dependencies"
Cohesion: 0.13
Nodes (15): dependencies, clsx@^2.1.1, framer-motion@^12.43.0, jspdf@^4.2.0, @radix-ui/react-dialog@^1.3.1, @radix-ui/react-dropdown-menu@^2.2.1, @supabase/supabase-js@^2.112.3, supercluster@^9.0.0 (+7 more)

### Community 7 - "Painel Territorial CT&I — SECTI Bahia"
Cohesion: 0.33
Nodes (5): Começando, Documentação, Grafo de conhecimento (graphify), Painel Territorial CT&I — SECTI Bahia, Scripts

### Community 9 - "MapMarkersAndPopups.jsx"
Cohesion: 0.14
Nodes (5): SingleAssetMarkerItem, SingleAssetPopupContent(), SingleCadeiaPopupContent(), SuperclusteredMarkers(), SideMap()

### Community 10 - "enrichAtivosImagesAndCoords.mjs"
Cohesion: 0.14
Nodes (26): args, chooseBestCoords(), __dirname, downloadAndOptimizeImage(), downloadEsriCenteredWebp(), fetchJsonWithStatus(), __filename, haversineMeters() (+18 more)

### Community 12 - "package.json"
Cohesion: 0.18
Nodes (10): @fontsource-variable/lexend@^5.3.0, playwright-core@^1.63.0, vite-plugin-node-polyfills@^0.28.0, description, name, type, version, @fontsource-variable/lexend (+2 more)

### Community 13 - "notes"
Cohesion: 0.67
Nodes (3): notes, tailwind, topojson

### Community 15 - "react"
Cohesion: 0.25
Nodes (4): lucide-react@^1.18.0, react@^18.3.1, lucide-react, react

## Knowledge Gaps
- **16 thin communities (<3 nodes) omitted from report** — run `graphify query` to explore isolated nodes.

## Suggested Questions
_Questions this graph is uniquely positioned to answer:_

- **Why does `react` connect `react` to `Hero.jsx`, `App.jsx`, `CursosPage.jsx`, `SideMap.jsx`, `MapMarkersAndPopups.jsx`, `DataContext.jsx`, `package.json`?**
  _High betweenness centrality (0.159) - this node is a cross-community bridge._
- **Should `Hero.jsx` be split into smaller, more focused modules?**
  _Cohesion score 0.1 - nodes in this community are weakly interconnected._
- **Why does `@supabase/supabase-js` connect `dependencies` to `enrichAtivosImagesAndCoords.mjs`, `package.json`?**
  _High betweenness centrality (0.090) - this node is a cross-community bridge._
- **Should `devDependencies` be split into smaller, more focused modules?**
  _Cohesion score 0.10526315789473684 - nodes in this community are weakly interconnected._
- **Why does `sharp` connect `devDependencies` to `enrichAtivosImagesAndCoords.mjs`, `package.json`?**
  _High betweenness centrality (0.089) - this node is a cross-community bridge._
- **Should `App.jsx` be split into smaller, more focused modules?**
  _Cohesion score 0.07474747474747474 - nodes in this community are weakly interconnected._
- **Should `CursosPage.jsx` be split into smaller, more focused modules?**
  _Cohesion score 0.052244897959183675 - nodes in this community are weakly interconnected._