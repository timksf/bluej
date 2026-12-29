# BlueJ

BlueJ is a Bluespec library for exposing FPGA design internals through JTAG.
It provides reusable TAP, register, clock-domain crossing, bus-access, Xilinx
`BSCANE2`, OpenOCD simulation, and RISC-V debug building blocks.

The current hardware flow targets Xilinx FPGAs through `BSCANE2`. The generic
TAP and register logic can also be used with external JTAG pins or in
simulation.

## Status

Available now:

- IEEE 1149.1-style TAP state machine with IDCODE and BYPASS registers.
- Read-only, write-only, read/write, pulse, and synchronized JTAG endpoints.
- A system builder that collects endpoints and derives their instruction map.
- A simple clock-crossing JTAG bus adapter.
- Xilinx `BSCANE2` integration and a nested-TAP tunnel.
- Bluesim, Verilog, and OpenOCD remote-bitbang simulation support.
- A RISC-V Debug Specification 0.13.2 JTAG DTM and parameterized RV32 Debug
  Module with multi-hart support and 8/16/32-bit System Bus Access.

Still experimental:

- Host tooling for driving the nested TAP tunnel through a Xilinx USER chain.
- FPGA examples outside the default Xilinx target.
- Hardware validation on additional boards.

## Requirements

- Git with submodule support.
- Nix flakes, or local installations of Bluespec, GCC, CMake, and Icarus
  Verilog.
- OpenOCD for the remote-bitbang example, included in the Nix shell.
- Vivado for the Xilinx FPGA flow.

The provided Nix development shell currently supports `x86_64-linux`. It
includes a pinned upstream OpenOCD, because the 0.12.0 release has no RTT
commands for RISC-V targets. Vivado is not included in that shell.

## Getting Started

Clone BlueJ and initialize only its direct dependencies:

```bash
git clone https://github.com/timksf/bluej.git
cd bluej
git submodule update --init
```

Do not add `--recursive`: BlueCSR has an optional BlueFabric submodule used by
its APB adapter, while BlueJ only uses the BlueCSR core.

Enter the development shell and run the smoke tests:

```bash
nix develop ./nix
make -C hdl smoke
```

## Using BlueJ

Add `hdl/src`, `dep/bluexlnx/src`, and `dep/bluecsr/src` to the Bluespec search
path. Projects based on BSVTools can include `BlueJ.mk`, which adds those paths
and the simulation support files automatically.

Automatic `rw` and `io` endpoints own destination-register writes and return `Empty`.
For caller-managed updates or side effects, use `jtag_endpoint` (or a `wo` helper)
and handle its `.updated` method in the caller. I/O endpoints accept a readback
value independently of the destination register, including constants.

A small JTAG system is constructed in two stages. First, define the endpoints
and TAP metadata inside a `JTAGSystem` context:

```bsv
import BlueJ :: *;

interface DebugRegs_ifc;
    method Bit#(32) control;
endinterface

module [JTAGSystem#(1, 8)] debug_regs(DebugRegs_ifc);
    jtag_meta_config(0, 11'h23, 16'h4567);
    jtag_set_reg_tdo(True);
    jtag_set_idcode_instr(8'h01);
    jtag_rst_to_idcode;

    Reg#(Bit#(32)) rg_control <- mkReg(0);
    jtag_reg_rw(rg_control, 8'h10);

    method control = rg_control;
endmodule
```

Then build the pin-level TAP in the TCK clock/reset domain. The TAP derives
the falling-edge clock internally; its TDO output register needs no reset:

```bsv
module mkDebugTAP(JTAGSystem_ifc#(DebugRegs_ifc));
    let system <- build_jtag_system(debug_regs);
    return system;
endmodule
```

The resulting interface exposes `tms`, `tdi`, and `tdo`, plus the design-side
interface returned by the context module. See
[`TestSystemAPI.bsv`](hdl/test/TestSystemAPI.bsv) for all endpoint variants and
[`jtag_clocking.md`](docs/jtag_clocking.md) for clocking requirements.

Synchronized register endpoints transfer events and payloads together through
`mkSyncFIFOFromCC(1, ...)`. Depth 1 minimizes storage, so increase the depth to absorb
bursts. Allow for CDC acknowledgment latency between events. Full FIFOs drop
incoming events in hardware and report fatal overflow in simulation. See
[system register crossings](docs/jtag_clocking.md#system-register-crossings).

## Source Tree

```text
.
├── BlueJ.mk                       BSVTools integration fragment
├── hdl/
│   ├── Makefile                   simulation and FPGA build entry point
│   ├── src/
│   │   ├── BlueJ.bsv              public package that re-exports the library
│   │   ├── JTAG_Types.bsv         shared interfaces and types
│   │   ├── JTAG_TAP.bsv           TAP state machine and controller
│   │   ├── JTAG_Reg.bsv           data, instruction, and BYPASS registers
│   │   ├── JTAG_Reg_Sync.bsv      registers synchronized to the system clock domain
│   │   ├── JTAG_System.bsv        endpoint helpers and system builder
│   │   ├── JTAG_BusAdapter.bsv    clock-crossing bus adapter
│   │   ├── JTAG2AXI.bsv           AXI4-Lite master on top of the bus adapter
│   │   ├── JTAG_Xilinx.bsv        BSCANE2 integration and nested-TAP tunnel
│   │   ├── JTAG_Lattice.bsv       ECP5 JTAGG user chain adapter, needs BlueLattice
│   │   ├── JTAG_BDPI.bsv          OpenOCD remote-bitbang driver for simulation
│   │   ├── ClockUtil.bsv          clock, reset, and TDO helpers
│   │   ├── RISCV_DMI.bsv          DMI types
│   │   ├── RISCV_DTM.bsv          RISC-V JTAG DTM
│   │   ├── RISCV_DM.bsv           RISC-V Debug Module
│   │   ├── RISCV_Debug.bsv        DTM and Debug Module combined
│   │   ├── bdpi/                  C++ side of the remote-bitbang driver
│   │   ├── fpga/                  example tops, constraints, and Vivado script
│   │   ├── rtl/                   Verilog cells imported through BVI
│   │   └── script/                Vivado constraints for JTAG2AXI
│   └── test/                      Bluesim, Verilog, and OpenOCD tests
├── docs/                          clocking and RISC-V debug design notes
├── dep/                           pinned direct Git submodules
└── nix/                           reproducible x86_64-linux development shell
```

The main public package is [`BlueJ.bsv`](hdl/src/BlueJ.bsv). Lower-level
packages can also be imported directly when a design needs only part of the
library.

## Bus Adapter

`mkJTAG_BusAdapterCore` exposes a JTAG data register and a typed bus client;
`mkJTAG_BusAdapter` also assigns the register a configurable JTAG instruction.
Address width `aw` and data width `dw` are type parameters, with `dw/8` byte
strobes and a total DR width of `aw + dw + dw/8 + 8` bits.

```text
MSB                                                                    LSB
| ignore | error | resp_valid | busy | dropped | write | addr | data | strb | resp |
|   1    |   1   |     1      |  1   |    1    |   1   |  aw  |  dw  | dw/8 |  2   |

Example: aw=32, dw=32, DR width=76 bits
  75       74       73         72      71        70     69:38  37:6   5:2    1:0
 ignore   error  resp_valid   busy   dropped    write   addr   data   strb   resp
```

Scans shift least-significant bit first. Capture-DR snapshots the current
response/status, and Update-DR submits the shifted request when `ignore=0`
and the adapter is idle. `write=1` selects a write; `write=0` selects a read.
`addr`, `data`, and `strb` become the bus request fields; incoming status fields
are ignored. Requests and responses cross between TCK and `bus_clk` through
depth-one asynchronous FIFOs.

Only one request may be outstanding. Acceptance sets `busy` and clears
`resp_valid`, `error`, and `dropped`; another request while busy is discarded
and sets `dropped`. Poll with `ignore=1` to avoid submitting another request.
A response updates `data`, sets `resp_valid`, clears `busy`, and sets `error`
for any response other than `OKAY`; completion remains visible until the next
accepted request. Continue clocking TCK to transfer the response and capture
it in a subsequent scan.

The AXI4-Lite version, `mkJTAG2AXI` in [`JTAG2AXI.bsv`](hdl/src/JTAG2AXI.bsv),
uses the same DR layout and exposes separate AXI4-Lite master read and write
interfaces through BlueAXI. It forwards byte strobes, sets `AxPROT=0`, maps
non-`OKAY` responses to `ERROR`, and returns zero data for write responses.

## Tests

Run one simulation by selecting its package through `RUN_TEST`:

```bash
make -C hdl RUN_TEST=TestTAP sim
```

Run the focused RISC-V debug tests with:

```bash
make -C hdl RUN_TEST=TestRISCVJTAGDTM sim
make -C hdl RUN_TEST=TestRISCVDM sim
make -C hdl RUN_TEST=TestRISCVDMMulti sim
make -C hdl RUN_TEST=TestBlueCSRUnmapped sim
```

Use `SIM_TYPE=VERILOG` to compile a test through Icarus Verilog:

```bash
make -C hdl RUN_TEST=TestTAP SIM_TYPE=VERILOG sim
```

The ECP5 user JTAG test runs the adapter against a behavioral model of the hard TAP in
[`hdl/test/models`](hdl/test/models) and needs BlueLattice:

```bash
make -C hdl RUN_TEST=TestLatticeJTAG SIM_TYPE=VERILOG VSIM=iverilog BLUELATTICE=<path to bluelattice> sim
```

## OpenOCD Simulation

The OpenOCD testbench exposes a remote-bitbang UNIX socket. Start the
simulation in one terminal:

```bash
make -C hdl RUN_TEST=TestOOCD sim
```

Then run the client in another terminal:

```bash
python3 hdl/test/bluej_openocd.py \
    --expect-idcode 0x474f \
    --expect-data 0x34fad707
```

The Python client starts OpenOCD with [`bluej.cfg`](hdl/test/bluej.cfg), then
uses ordinary `irscan`, `drscan`, and `runtest` Tcl commands. Its `--backend
bitbang` mode bypasses OpenOCD and is intended only for transport diagnostics.

## RISC-V Debug

`mkRISCVDTM` provides a standalone five-bit JTAG DTM with a typed DMI client.
`mkRISCVDM` provides the Debug Module, direct per-hart register-access ports,
and a typed system-memory client. `mkRISCVJTAGDebug` connects the two into a
pin-level debug system.

The implementation targets the
[RISC-V External Debug Support Specification 0.13.2](https://docs.riscv.org/reference/debug-trace-ras/debug/v0.13.2/_attachments/riscv-debug.pdf).
See [`riscv_dtm.md`](docs/riscv_dtm.md) for the implemented profile,
interfaces, register map, reset behavior, and verification scope.

OpenOCD can use RTT through System Bus Access while the hart keeps running. The
OpenOCD in the Nix shell needs two settings for a hart without writable `misa`
and without address translation.

```tcl
<target> configure -detect-misa off
init
riscv virt2phys_mode off
```

## Xilinx FPGA Flow

The default example, `mkFPGATestSimpleTop`, uses `BSCANE2` USER3 and exposes a
synchronized register controlling four LED outputs.

Generate Bluespec Verilog:

```bash
make -C hdl fpga-verilog
```

Run the default Vivado Tcl flow:

```bash
make -C hdl fpga-vivado
```

The defaults are:

- Top module: `mkFPGATestSimpleTop`
- Main package: `FPGATop`
- Part: `xcku3p-ffvb676-2-e`
- Constraints: `hdl/src/bluej_simple.xdc`
- Vivado script: `hdl/src/synth.tcl`
- `BSCANE2` chain: USER3

Override `FPGA_TOP_MODULE`, `FPGA_MAIN_MODULE`, `PART`, `CONSTRAINTS`, or
`SCRIPT` as needed for another design.

## Documentation

- [`docs/jtag_clocking.md`](docs/jtag_clocking.md): JTAG clocks, resets, TDO
  timing, and clock-domain crossings.
- [`docs/riscv_dtm.md`](docs/riscv_dtm.md): RISC-V DTM/DM architecture,
  supported profile, register map, and tests.
- [`TestSystemAPI.bsv`](hdl/test/TestSystemAPI.bsv): endpoint and system-builder
  examples.
- [`TestBSCANNested.bsv`](hdl/test/TestBSCANNested.bsv): Xilinx nested-TAP
  tunnel protocol example.

## License
MIT.
