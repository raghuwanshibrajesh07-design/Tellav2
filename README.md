# Tella v2 — Native Flutter + Rust Novel Extractor

Native Android novel dialogue & scene extractor powered by a pure Rust FFI engine (`librust_core.so`) and a dark-glass Flutter UI.

## Features
- **Rust Core Engine**: Fast EPUB, TXT, and HTML chapter parsing with automatic context-window merging and exact UTF-16 keyword highlights.
- **Tella (Satella) Accent Theme**: Default Shadow Amethyst & Silver palette plus customizable accent themes.
- **Custom Wallpaper & Glass Controls**: Gallery wallpaper picker with live Blur and Dimmer sliders.
- **Saved Folders & Manual Moments**: Organize bookmarked scenes into custom folders (`Shadow Garden`, `Arc 2`, etc.), swipe right or tap Bookmark for one-tap folder filing, add manual moments/notes without copy-pasting, and export/backup archives.
- **Custom Launcher Icon**: Automatically built from `app_icon.png` during GitHub Actions CI.
