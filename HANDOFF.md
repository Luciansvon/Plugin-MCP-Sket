# Ringkasan Rilis SketchUp MCP v0.5.0

**Mulai dari [Verifikasi](docs/VERIFICATION.md) dan [Arsitektur](ARCHITECTURE.md).** Versi `0.5.0` teruji langsung pada **SketchUp Desktop 27.0.277 (Windows)** bersama server MCP Python `0.5.0` dan **Blender 5.1 Cycles (NVIDIA RTX 3050 OPTIX + AgX)**.

## Ringkasan kemampuan v0.5.0

- **32 tool MCP terverifikasi**: pemodelan solid, transformasi grup, material warna dan PBR (`create_textured_material`), ekspor/impor (`.skp`, `.glb`, `.usdz`, `.obj`, `.fbx`, `.dae`), kontrol kamera, batch 1 langkah Undo (`run_batch`), pratinjau langsung panel (`push_render_preview`), serta render studio fokus produk utama (`render_studio_cycles`, `render_studio_gallery`).
- **Render fotorealistis Blender Cycles GPU (`AgX`)**: dilengkapi penyempurnaan shader otomatis (kaca arsitektural tembus cahaya matahari, mikro-bevel tepi furnitur, serat kayu birch prosedural, kain linen berserat, lampu lantai menyala hangat, Depth of Field optik) dengan pratinjau bertahap langsung ke tab Preview SketchUp.
- **Otomasi aset 3D & tekstur PBR**: **Poly Haven**, **ambientCG**, **Poly Pizza**, **Sketchfab** OAuth 2.0, dan pustaka lokal.
