# Extended Brainfuck 8-bit CPU (VHDL)

Synthesizable 8-bit processor in VHDL that executes an extended Brainfuck instruction set over a unified 8 KiB program/data RAM. Developed as Project 1 for the **Design of Computer Systems (INP)** course at the Faculty of Information Technology, Brno University of Technology (2025).

## Attribution

- **My implementation:**
  - `behavioral` CPU architecture in `zadani/src/cpu.vhd`
  - Brainfuck program in `zadani/src/login.b` (outputs `xseryra00`)
  - Exploratory standalone testbench in `zadani/tb/cpu_tb.vhd`
- **University-provided template and harness:**
  - Entity interface in `zadani/src/cpu.vhd`, cocotb test suite and precompiled `cpu_lib` binaries in `zadani/test/`, simulator scripts (`runsim.do`, `runsim2.do`, `vivado.tcl`), and PYNQ-Z2 FPGA demo files in `zadani/test/scripts/src/` are copyright Brno University of Technology, Faculty of Information Technology (Zdeněk Vašíček, INP 2024/2025).

## Architecture

The CPU implements a von Neumann architecture with a shared 8,192 × 8-bit synchronous RAM (`DATA_ADDR(12:0)`, `DATA_RDATA`, `DATA_WDATA`, `DATA_RDWR`, `DATA_EN`), keyboard input handshake (`IN_REQ`, `IN_VLD`, `IN_DATA`), and LCD output handshake (`OUT_BUSY`, `OUT_WE`, `OUT_DATA`, `OUT_INV`).

1. **Startup initialization:** After `RESET` is released and `EN = '1'`, a dedicated `SCAN_PC` counter scans RAM from `0x0000` until it finds the code/data delimiter `@` (`0x40`), initializes `PTR` to `SCAN_PC + 1`, asserts `READY = '1'`, and starts instruction fetch at `PC = 0x0000`.
2. **Datapath:**
   - `PC` (13-bit instruction pointer), `SCAN_PC` (13-bit initialization scanner), `PTR` (13-bit circular data pointer wrapping between `0x0000` and `0x1FFF`), and `CNT_OUT` (14-bit bracket nesting counter for loops).
   - `MX1` (`ADDRESS_SELECT`) muxes `DATA_ADDR` between `SCAN_PC`, `PC`, and `PTR`.
   - `MX2` muxes `DATA_WDATA` between `IN_DATA`, `DATA_REG + 1`, `DATA_REG - 1`, and the immediate register `HEX_WR`.
3. **Control unit:** Single-process synchronous FSM handling startup scan, instruction fetch/decode, read-modify-write memory operations, loop bracket matching, I/O handshakes, and halt (`DONE = '1'`).

### Supported Instruction Set

| Instruction | Opcode | Operation |
| :--- | :--- | :--- |
| `>` | `0x3E` | Increment `PTR` (wraps mod 8192) |
| `<` | `0x3C` | Decrement `PTR` (wraps mod 8192) |
| `+` | `0x2B` | Increment `*PTR` |
| `-` | `0x2D` | Decrement `*PTR` |
| `[` | `0x5B` | If `*PTR == 0`, jump past matching `]` |
| `]` | `0x5D` | If `*PTR != 0`, jump back to matching `[` |
| `(` | `0x28` | Start `do-while` loop |
| `)` | `0x29` | If `*PTR != 0`, jump back to matching `(` |
| `.` | `0x2E` | Wait until `OUT_BUSY = '0'`, write `*PTR` to `OUT_DATA` with `OUT_WE = '1'` |
| `,` | `0x2C` | Assert `IN_REQ = '1'`, wait for `IN_VLD = '1'`, store `IN_DATA` to `*PTR` |
| `0`–`9`, `A`–`F` | `0x30`–`0x39`, `0x41`–`0x46` | Write immediate `0xV0` (upper nibble = hex digit `V`) to `*PTR` |
| `@` | `0x40` | Code/data delimiter; halts execution and asserts `DONE = '1'` |

All other byte values are ignored (`PC <= PC + 1`), allowing inline comments in Brainfuck programs.

## Repository Structure

```text
.
├── zadani/
│   ├── requirements.txt          # Python dependencies for cocotb tests
│   ├── src/
│   │   ├── cpu.vhd               # 8-bit Brainfuck CPU entity + behavioral architecture
│   │   └── login.b               # Brainfuck program printing xseryra00
│   ├── tb/
│   │   └── cpu_tb.vhd            # Exploratory standalone VHDL testbench
│   └── test/
│       ├── Makefile              # GHDL / Questa / Vivado targets
│       ├── cpu.py                # cocotb test cases
│       └── scripts/              # Course-provided test library & PYNQ-Z2 FPGA demo files
```

## Prerequisites & Setup

- **GHDL** (tested with GHDL 4.1.0, `--ieee=synopsys -fexplicit`)
- **Python 3.12** (matched to the precompiled `cp312` `cpu_lib` module in `zadani/test/scripts/`)
- **GNU Make**
- *Optional:* GTKWave or Surfer to inspect generated `build/wave.ghw` waveforms; QuestaSim (`make questa`) or Xilinx Vivado (`make bitstream`) for FPGA synthesis on PYNQ-Z2.

Create a virtual environment and install the Python test dependencies:

```bash
python3.12 -m venv .venv
source .venv/bin/activate
pip install -r zadani/requirements.txt
```

## Running Tests

From `zadani/test` with the virtual environment activated:

```bash
cd zadani/test

# Run behavioral simulation with GHDL + cocotb
make

# Run a single test case
TESTCASE=test_while_loop make

# Synthesize cpu.vhd with GHDL and run the same tests on the synthesized netlist
make synthesized

# Remove generated build artifacts
make clean
```

Waveforms are written to `zadani/test/build/wave.ghw`.

### Expected Results

All 10 core CPU tests pass on both behavioral (`make`) and post-synthesis (`make synthesized`) simulations:
`test_reset`, `test_init`, `test_increment`, `test_decrement`, `test_move`, `test_print`, `test_input`, `test_while_loop`, `test_do_loop`, and `test_fastinit`.

**Note on `test_login`:** The course-provided `cpu_lib` harness reads the current OS username and compares it against the output of `zadani/src/login.b`. Because `login.b` prints `xseryra00`, `test_login_<user>` only passes when run under a user named `xseryra00` (on other accounts it reports `assert 'xseryra00' == '<your-user>'`, confirming `login.b` itself executed correctly).

## Limitations & Design Notes

- **Optional `~` extension not implemented:** The optional FPGA bonus instruction `~` (`0x7E`, toggling `OUT_INV`) is not implemented; `OUT_INV` is held at `'0'`.
- **Legacy IEEE libraries:** `zadani/src/cpu.vhd` uses `ieee.std_logic_arith` and `ieee.std_logic_unsigned` as provided in the course template, so GHDL requires `--ieee=synopsys -fexplicit` (already configured in `zadani/test/Makefile`).
- **Standalone testbench (`zadani/tb/cpu_tb.vhd`):** Kept as an exploratory testbench from early development; it models combinational RAM reads rather than the synchronous RAM timing expected by the final FSM, so use the cocotb suite in `zadani/test/` for verification.
- **Test library platform:** The course-provided `cpu_lib` extension is precompiled for Python 3.12 on `x86_64` Linux and Windows.

## References

- Brainfuck language overview: https://esolangs.org/wiki/Brainfuck
