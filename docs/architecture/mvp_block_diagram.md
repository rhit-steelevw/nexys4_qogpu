# QOGPU MVP Block Diagram and Interface List

RQ-79 · Sprint 1 · Owner: Vance Steele

**Scope:** the original MVP targets two overlapping flat-colored triangles. The current A/B/C prototype adds a preloaded normalized cube and per-vertex rotation; its interfaces are listed below. Texturing is deferred, and color/triangle adaptation to the downstream MVP remains integration work.

**Flow:** A → B → C → D → E1 → E2 → E3 → E4 → E6 → memory controller → VGA (E5 skipped until texturing)

- 16.16 signed fixed point in the shared buffer
- Screen space is 320x240 after Block C
- RGB332 framebuffer in BRAM (320x240x8), 2x scaled to 640x480 by VGA
- Depth buffer behind the memory controller, `DEPTH_W` = 8 by default
- valid/ready between blocks, one clock domain (`clk_i`, `rst_n_i` active low)

**Handshake:** a transfer happens on the rising edge where `valid` and `ready` are both high. A source must not wait for `ready` before raising `valid`, and must hold its payload steady until the transfer happens.

## Summary

| Block | Inputs | Outputs | Handshake | Owner task |
|---|---|---|---|---|
| A command controller | rotation writes, start, clear/frame done, error | active rotation, clear request, frame start, status | frame valid/ready to B; pulse request to clear engine | RQ-86, RQ-102 |
| B triangle fetch | frame start from A, asset ROM data | 3 vertex IDs and XYZ, last marker, error | frame valid/ready from A; triangle valid/ready to C adapter | RQ-108 |
| C vertex transform (three instances) | one normalized vertex per lane, rotation from A | screen XY, depth, vertex ID, last marker per lane | vertex valid/ready; triangle coordination required | RQ-91 |
| D setup | 3 screen-space vertices | bounding box, edge coefficients, area | valid/ready | RQ-92 |
| E1+E2 scan and coverage (`raster_scan`) | triangle setup | every bounding-box pixel + edge values + kill flag | valid/ready | RQ-93 |
| E3 depth interp (`depth_interp`) | pixel + edge values | covered pixels + z, one marker per triangle | valid/ready | RQ-93 |
| E4 depth test | pixel + z | pixel + pass/fail | valid/ready; memory req/rsp | RQ-94 |
| E6 write-back | passing pixel + z | color write, depth write, done | valid/ready; memory req | RQ-95 |
| Memory controller | requests from clear, E4, E6 | read data | req/rsp (valid/ready) | RQ-106, RQ-107, RQ-109 |
| Framebuffer | writes from clear/E6 | pixel data to VGA | fixed 1-cycle BRAM read | RQ-84 |
| Clear engine | clear request from A | framebuffer + depth fill | memory req; done pulse | RQ-89 |
| VGA | framebuffer data | hsync, vsync, RGB | fixed 1-cycle BRAM read | RQ-83, RQ-87 |

## Ports by block

Clock and reset ports are explicit in the A/B/C tables: these entities use `clk_i` and `rstn_i` (active low); downstream interfaces below use `rst_n_i`. Edge and area widths follow numeric contract rule 9 (`docs/spec/qogpu_numeric_contract.md`).

### Block A: command controller

The current prototype uses `command_controller`. It accepts local rotation writes and a frame request, clears both buffers, then starts B once per frame. Geometry is held in a separate asset ROM; A has no XBUS or geometry read ports. `DEPTH_W` ranges from 1 to 16 and defaults to 8.

See [Block A documentation](block_a.md) for sequencing and implementation details. Directions are relative to this block; C lists one vertex lane.

| Port | Dir | Width | Description |
| --- | --- | ---: | --- |
| `clk_i` | in | 1 | Common pipeline clock. |
| `rstn_i` | in | 1 | Synchronous active-low reset. Returns the controller to idle, clears error status, and resets both rotation banks to the default +15-degree X/Y view (Z identity). |
| `start_i` | in | 1 | One-cycle frame request. Accepted only while idle with no current or latched error; busy requests are not queued. |
| `busy_o` | out | 1 | High during clearing, the launch handshake with B, and the wait for frame completion. Check `error_o` as well before requesting another frame. |
| `done_o` | out | 1 | Pulses for one cycle when a frame finishes without an error. |
| `err_i` | in | 1 | Pipeline error indication. A sampled high latches `error_o`. |
| `error_o` | out | 1 | Sticky error status. Blocks new frames and suppresses the success pulse until shared pipeline reset. Does not cancel a frame or retract a pending start handshake. |
| `rot_wr_en_i` | in | 1 | Enables a write to one pending rotation register on the rising edge. |
| `rot_wr_sel_i` | in | 3 | Unsigned selector: 0 = cos X, 1 = sin X, 2 = cos Y, 3 = sin Y, 4 = cos Z, 5 = sin Z. Writes to selectors 6 and 7 are ignored. |
| `rot_wr_data_i` | in | 32 | Bit pattern of the signed 16.16 value to write. |
| `cos_x_o` | out | 32 | Active cosine for rotation about X, signed 16.16. |
| `sin_x_o` | out | 32 | Active sine for rotation about X, signed 16.16. |
| `cos_y_o` | out | 32 | Active cosine for rotation about Y, signed 16.16. |
| `sin_y_o` | out | 32 | Active sine for rotation about Y, signed 16.16. |
| `cos_z_o` | out | 32 | Active cosine for rotation about Z, signed 16.16. |
| `sin_z_o` | out | 32 | Active sine for rotation about Z, signed 16.16. |
| `clr_start_o` | out | 1 | One-cycle request to the clear engine. The clear engine must accept the pulse. |
| `clr_color_o` | out | 8 | Framebuffer clear color: RGB332 black (`0x00`). |
| `clr_depth_o` | out | `DEPTH_W` | Depth clear value: all ones, the maximum depth in the [memory interface](../spec/memory_interface.md). |
| `clr_done_i` | in | 1 | Clear engine confirms both buffers are cleared, per the memory backend's write completion contract. Block A waits for this before launching B. |
| `frame_start_valid_o` | out | 1 | Requests that Block B begin a frame. Held high until the launch handshake is accepted. |
| `frame_start_ready_i` | in | 1 | Block B can accept a frame request. One frame launches on a rising edge with ready and valid both high. B then controls when it fetches each triangle. |
| `frame_done_i` | in | 1 | Downstream pipeline reports that the final triangle has finished and all frame writes are complete under the memory interface contract. Acceptance of the launch by B does not complete the frame. |

### Block B: triangle fetch

The current prototype uses `triangle_fetch`. It reads a face count from header word 1023, traverses selected faces (12 in the cube), and reads IDs and XYZ from the separate synchronous asset ROM, and presents complete triangles to C. IDs remain 1-based, and the vertex count is fixed at 24.

See [Block B documentation](block_b.md) for sequencing and implementation details. Directions are relative to this block; C lists one vertex lane.

| Port | Dir | Width | Description |
| --- | --- | ---: | --- |
| `clk_i` | in | 1 | Common pipeline clock. |
| `rstn_i` | in | 1 | Synchronous active-low shared reset. Returns B to idle, clears the error and payload registers, and resets traversal to face 1. |
| `frame_start_valid_i` | in | 1 | Frame request from A. A holds the request until B accepts it with ready and valid both high. |
| `frame_start_ready_o` | out | 1 | High while B is idle and able to accept a frame request. Low during fetching, triangle presentation, and fault. |
| `mem_addr_o` | out | 10 | Unsigned BRAM word address, connected to `asset_memory.addr`. |
| `mem_data_i` | in | 32 | Returned BRAM word: an unsigned vertex ID or the bit pattern of a signed 16.16 coordinate, depending on the current read. |
| `triangle_valid_o` | out | 1 | A complete triangle is available. Held high until C accepts it. |
| `triangle_ready_i` | in | 1 | C can capture the complete triangle. A transfer occurs on a rising edge with ready and valid both high. |
| `triangle_last_o` | out | 1 | High while presenting the final selected face within the header count. Travels with the triangle and remains stable during backpressure; low outside triangle presentation. |
| `err_o` | out | 1 | Sticky malformed-header, empty-selection, or invalid-vertex-ID error. B stops fetching and requires shared reset before accepting another frame. Connects to A's `err_i`. |
| `vertex_a_id_o` | out | 32 | Unsigned vertex ID in the first slot of the face, preserved as 1-based. |
| `vertex_a_x_o` | out | 32 | Vertex A X coordinate, signed 16.16. |
| `vertex_a_y_o` | out | 32 | Vertex A Y coordinate, signed 16.16. |
| `vertex_a_z_o` | out | 32 | Vertex A Z coordinate, signed 16.16. |
| `vertex_b_id_o` | out | 32 | Unsigned vertex ID in the second slot of the face, preserved as 1-based. |
| `vertex_b_x_o` | out | 32 | Vertex B X coordinate, signed 16.16. |
| `vertex_b_y_o` | out | 32 | Vertex B Y coordinate, signed 16.16. |
| `vertex_b_z_o` | out | 32 | Vertex B Z coordinate, signed 16.16. |
| `vertex_c_id_o` | out | 32 | Unsigned vertex ID in the third slot of the face, preserved as 1-based. |
| `vertex_c_x_o` | out | 32 | Vertex C X coordinate, signed 16.16. |
| `vertex_c_y_o` | out | 32 | Vertex C Y coordinate, signed 16.16. |
| `vertex_c_z_o` | out | 32 | Vertex C Z coordinate, signed 16.16. |

### Block C: vertex transform

The current prototype uses `vertex_transform`, one vertex per instance. Three instances can transform the A/B/C slots in parallel. Each captures XYZ and the rotation coefficients, rotates X then Y then Z, and maps to screen XY and unsigned depth. `DEPTH_W` ranges from 1 to 16 and defaults to 8.

See [Block C documentation](block_c.md) for sequencing and implementation details. Directions are relative to this block; C lists one vertex lane.

| Port | Dir | Width | Description |
| --- | --- | ---: | --- |
| `clk_i` | in | 1 | Common pipeline clock. |
| `rstn_i` | in | 1 | Active-low reset. Datapath and state reset synchronously; ready and output valid are suppressed whenever reset is low. |
| `in_valid_i` | in | 1 | Input coordinates, coefficients, and metadata are available. Captured when input valid and ready are both high. |
| `in_ready_o` | out | 1 | C is idle and can accept one vertex. Low while flushing, computing, or holding an output. |
| `in_x_i` | in | 32 | Model-space X coordinate, signed 16.16. |
| `in_y_i` | in | 32 | Model-space Y coordinate, signed 16.16. |
| `in_z_i` | in | 32 | Model-space Z coordinate, signed 16.16. |
| `in_id_i` | in | 32 | Unsigned vertex ID, preserved without modification. |
| `in_last_i` | in | 1 | Marker that the vertex belongs to the last triangle of the frame. |
| `cos_x_i` | in | 32 | Cosine for rotation about X, signed 16.16. |
| `sin_x_i` | in | 32 | Sine for rotation about X, signed 16.16. |
| `cos_y_i` | in | 32 | Cosine for rotation about Y, signed 16.16. |
| `sin_y_i` | in | 32 | Sine for rotation about Y, signed 16.16. |
| `cos_z_i` | in | 32 | Cosine for rotation about Z, signed 16.16. |
| `sin_z_i` | in | 32 | Sine for rotation about Z, signed 16.16. |
| `out_valid_o` | out | 1 | Transformed vertex is available. Asserted independently of downstream ready and held until accepted. |
| `out_ready_i` | in | 1 | Downstream can capture the result. Acceptance requires output valid and ready both high. |
| `out_x_o` | out | 32 | Screen X coordinate, signed 16.16. |
| `out_y_o` | out | 32 | Screen Y coordinate, signed 16.16 with positive Y downward. |
| `out_z_o` | out | `DEPTH_W` | Unsigned integer depth. |
| `out_id_o` | out | 32 | Original unsigned vertex ID. |
| `out_last_o` | out | 1 | Original last-triangle marker. Meaningful only with output valid. |

Integration notes for A, B, and C:

- A's frame-start valid/ready ports connect to B's corresponding frame-start ports. B reports invalid vertex IDs through A's `err_i`.
- A supplies the six frame-stable rotation coefficients to each C instance. B supplies each vertex slot's XYZ and ID, plus the shared last-triangle marker.
- The three C lanes require coordinated input acceptance and output assembly into one triangle. That wrapper is not included in the per-vertex C entity.
- B and C currently have no face-color ports. The downstream D interface below still requires color, so color sourcing and the triangle adapter remain integration work.
- A receives frame completion from downstream after the final triangle's writes complete; neither B returning idle nor a C output transfer alone completes the frame.

### Block D: triangle setup

| Port | Dir | Width | Description |
|---|---|---|---|
| `in_valid_i` / `in_ready_o` | in / out | 1 | Handshake from C |
| `in_v{0,1,2}_{x,y}_i` | in | 32 each | Screen coordinates |
| `in_v{0,1,2}_z_i` | in | `DEPTH_W` each | Depth |
| `in_color_i`, `in_last_i` | in | 8, 1 | Pass-through |
| `out_valid_o` / `out_ready_i` | out / in | 1 | Handshake to E1 |
| `out_tri_o` | out | `tri_t` | One record, see `rtl/raster_pkg.vhd`; fields below |

Fields of `tri_t`:

| Field | Width | Description |
|---|---|---|
| `xmin`, `xmax` | 9 | Bounding box x, clamped to screen |
| `ymin`, `ymax` | 8 | Bounding box y, clamped to screen |
| `a(0..2)` | 25 each | Edge x coefficient A_i = y_i − y_{i+1}, signed Q16 difference |
| `b(0..2)` | 26 each | Edge y coefficient B_i = x_{i+1} − x_i, signed Q16 difference |
| `vx(0..2)`, `vy(0..2)` | 32 each | Vertex positions, the reference point of each edge function |
| `area2` | 51 | Twice the triangle area, ≥ 0 after winding normalization (rule 12) |
| `tl` | 3 | Top-left flag per edge (rule 11) |
| `z(0..2)` | 16 each | Vertex depths, low `DEPTH_W` bits used |
| `color`, `last` | 8, 1 | Pass-through |
| `empty` | 1 | Zero-area triangle; only sent when it is the last one, so the frame still finishes |

### E1+E2: scan and coverage (`raster_scan`)

One entity: the incremental edge values move with the scan position, so splitting scan and coverage would only pass three 51-bit values across a handshake. `rasterizer` wraps this block and E3 behind E4's port list.

| Port | Dir | Width | Description |
|---|---|---|---|
| `in_valid_i` / `in_ready_o` | in / out | 1 | Handshake from D; ready only when idle |
| `in_tri_i` | in | `tri_t` | D's output, latched on the transfer |
| `out_valid_o` / `out_ready_i` | out / in | 1 | Handshake to E3 |
| `out_scan_o` | out | `scan_t` | One bounding-box pixel, see below |

Fields of `scan_t` (`rtl/raster_pkg.vhd`):

| Field | Width | Description |
|---|---|---|
| `px`, `py` | 9, 8 | Pixel, row-major over the bounding box |
| `e(0..2)` | 51 each | E_i at the pixel center, signed 18.32 raw |
| `kill` | 1 | Not covered, or the marker of an empty triangle |
| `eot`, `eof` | 1, 1 | Last pixel of the triangle (xmax, ymax); the same on the frame's last triangle |
| `z(0..2)`, `area2` | `DEPTH_MAX_W` each, 51 | Carried for E3, so nothing downstream reads a held `tri_t` |
| `color` | 8 | Carried for E6 |

An `empty` triangle gives one pixel at (xmin, ymin) with `kill`, `eot` and `eof` set.

### E3: depth interpolation (`depth_interp`)

| Port | Dir | Width | Description |
|---|---|---|---|
| `in_valid_i` / `in_ready_o` | in / out | 1 | Handshake from E1+E2 |
| `in_scan_i` | in | `scan_t` | |
| `out_valid_o` / `out_ready_i` | out / in | 1 | Handshake to E4 |
| `out_px_o`, `out_py_o` | out | 9, 8 | Pixel |
| `out_z_o` | out | `DEPTH_W` | Interpolated depth (rule 10) |
| `out_kill_o`, `out_eot_o`, `out_eof_o` | out | 1 each | Pass-through |
| `out_color_o` | out | 8 | Face color, for E6 |

Generic `INTERP`: `false` passes z_0 and is exact only when z_0 = z_1 = z_2.

Killed pixels without `eot` or `eof` are dropped here. E4 sees every covered pixel, plus one killed marker per triangle (the last one also has `eof`).

### E4: depth test

| Port | Dir | Width | Description |
|---|---|---|---|
| `in_valid_i` / `in_ready_o` | in / out | 1 | Handshake from E3 |
| `in_px_i`, `in_py_i`, `in_z_i` | in | 9, 8, `DEPTH_W` | Pixel and depth |
| `in_kill_i`, `in_eot_i`, `in_eof_i` | in | 1 each | Markers |
| `mem_*` | — | — | Memory client port, read only (see below) |
| `out_valid_o` / `out_ready_i` | out / in | 1 | Handshake to E6 |
| `out_px_o`, `out_py_o`, `out_z_o` | out | 9, 8, `DEPTH_W` | Pixel and depth |
| `out_kill_o` | out | 1 | Set if killed or depth test failed |
| `out_eot_o`, `out_eof_o` | out | 1 each | Markers |

Skips the read when `in_kill_i` is set

**Status:** `rtl/depth_test.vhd` does not have the kill, eot, eof or color ports yet. It takes `px`, `py`, `pz`, `pu`, `pv` and outputs `pass_x/y/z/u/v`, and `writeback` takes `pass_color`. Until E4 and E6 carry the markers and color, the top level has to drop markers before E4 (a killed fragment is consumed, not forwarded), carry color around E4, and make `frame_done` itself from the `eof` marker.

### E6: write-back

| Port | Dir | Width | Description |
|---|---|---|---|
| `in_valid_i` / `in_ready_o` | in / out | 1 | Handshake from E4 |
| `in_px_i`, `in_py_i`, `in_z_i` | in | 9, 8, `DEPTH_W` | Pixel and depth |
| `in_kill_i`, `in_eot_i`, `in_eof_i` | in | 1 each | Markers |
| `in_tri_i` | in | — | Face color |
| `fb_we_o` | out | 1 | Framebuffer write enable |
| `fb_waddr_o` | out | 17 | Framebuffer address (y*320 + x) |
| `fb_wdata_o` | out | 8 | Color, RGB332 |
| `mem_*` | — | — | Memory client port, write only (see below) |
| `tri_done_o` | out | 1 | Pulse on the `eot` pixel |
| `frame_done_o` | out | 1 | Pulse on the `eof` pixel, to A |

### Memory controller: client port (one per client)

Clients: clear engine (write), E4 (read), E6 (write), latency and ordering rules go in the memory interface

| Port | Dir (client side) | Width | Description |
|---|---|---|---|
| `mem_req_valid_o` | out | 1 | Request valid |
| `mem_req_ready_i` | in | 1 | Controller accepts request |
| `mem_req_we_o` | out | 1 | 1 = write, 0 = read |
| `mem_req_addr_o` | out | 17 | Depth word address (y*320 + x) |
| `mem_req_wdata_o` | out | `DEPTH_W` | Write data |
| `mem_rsp_valid_i` | in | 1 | Read data valid, one-cycle pulse; there is no response back-pressure (memory interface rule 9) |
| `mem_rsp_rdata_i` | in | `DEPTH_W` | Read data |

The controller's back-end (BRAM, or DDR2 through the MIG core) is chosen by `MEM_BACKEND` and is not seen by the pipeline

### Framebuffer

| Port | Dir | Width | Description |
|---|---|---|---|
| `wr_en_i` | in | 1 | Write enable (from clear engine or E6) |
| `wr_addr_i` | in | 17 | Write address |
| `wr_data_i` | in | 8 | RGB332 |
| `rd_addr_i` | in | 17 | Read address from VGA |
| `rd_data_o` | out | 8 | Read data, 1-cycle latency |

### Clear engine

| Port | Dir | Width | Description |
|---|---|---|---|
| `start_i` | in | 1 | From A |
| `color_i` | in | 8 | Clear color |
| `depth_i` | in | `DEPTH_W` | Clear depth |
| `fb_we_o`, `fb_waddr_o`, `fb_wdata_o` | out | 1, 17, 8 | Framebuffer write |
| `mem_*` | — | — | Memory client port, write only |
| `done_o` | out | 1 | Pulse when both buffers are filled |

### VGA

| Port | Dir | Width | Description |
|---|---|---|---|
| `fb_raddr_o` | out | 17 | Framebuffer address, 2x2 doubled |
| `fb_rdata_i` | in | 8 | RGB332 |
| `pix_en_i` | in | 1 | Pixel-rate enable (one clock in four at 100 MHz) |
| `vga_hs_n_o` | out | 1 | Horizontal sync, active low |
| `vga_vs_n_o` | out | 1 | Vertical sync, active low |
| `vga_r_o` | out | 3 | Red |
| `vga_g_o` | out | 3 | Green |
| `vga_b_o` | out | 2 | Blue |

640x480@60 timing from a pixel enable on the system clock (one clock domain). RGB and syncs leave from registers. The top level maps RGB332 onto the board's 4-4-4 VGA pins.
