package JTAG_Lattice;

import Vector :: *;
import BuildVector :: *;
import Clocks :: *;

import JTAGG :: *;
import LatticeClockWires :: *;
import JTAG_Types :: *;

//ECP5 instructions (8 bit IR) selecting the two user data registers
Bit#(8) c_INSTR_ER1 = 8'h32;
Bit#(8) c_INSTR_ER2 = 8'h38;

interface JTAGG_BlueJ_ifc;
    interface Clock                tck;
    interface JTAG_Ctrl_Up_ifc#(1) tap_ctrl;
    method Bit#(1) tdi;
    method Action  tdo(Bit#(1) b);
endinterface

/*
 * One ECP5 JTAGG user chain (ER1 or ER2) with the control semantics of BSCANE2, for BlueJ scan targets.
 * The hard TAP registers JCE/JSHIFT/JUPDATE on rising JTCK, so they describe the state entered at the last edge and
 * change just after the edge at which targets act on them. They are registered again on falling JTCK and held across
 * the next rising edge, when the matching TDI bit is sampled. JTAGG has no select output: the chain enable marks a
 * scan of this chain, update is only passed on for such a scan, and select is high while any control is.
 * JTDI is registered by the hard TAP on rising JTCK as well. tck_delay kept LUT4 stages delay the TCK of the
 * targets so they sample the new JTDI on the same edge (LiteX ECP5JTAG uses eight). TDO is registered by the
 * hard TAP on falling JTCK. Targets are clocked by tck and see TCK at 10 MHz or less.
 */
module mkJTAGG_BlueJ#(Integer chain, Integer tck_delay)(JTAGG_BlueJ_ifc);
    if(chain != 1 && chain != 2)
        error("JTAGG user chain must be 1 (ER1) or 2 (ER2)");

    JTAGG_Config    cfg     = JTAGG_Config { p_ER1: chain == 1 ? "ENABLED" : "DISABLED", p_ER2: chain == 2 ? "ENABLED" : "DISABLED" };
    JTAGGUser_ifc   i_tap   <- mkJTAGGUser(cfg);
    ClockGenIfc     i_delay <- mkLUTClockDelay(tck_delay, i_tap.jtck);
    ClockDividerIfc i_fall  <- mkClockInverter(clocked_by i_tap.jtck, reset_by noReset);

    Clock clk_tck  = i_delay.gen_clk;
    Clock clk_fall = i_fall.slowClock;

    CrossingReg#(Bool) rg_capture  <- mkNullCrossingReg(clk_tck, False, clocked_by clk_fall, reset_by noReset);
    CrossingReg#(Bool) rg_shift    <- mkNullCrossingReg(clk_tck, False, clocked_by clk_fall, reset_by noReset);
    CrossingReg#(Bool) rg_update   <- mkNullCrossingReg(clk_tck, False, clocked_by clk_fall, reset_by noReset);
    Reg#(Bool)         rg_selected <- mkReg(False, clocked_by clk_fall, reset_by noReset);
    Wire#(Bit#(1))     w_tdo       <- mkDWire(0, clocked_by clk_tck, reset_by noReset);

    Bool ce = chain == 1 ? i_tap.jce1 : i_tap.jce2;

    rule r_controls;
        rg_capture  <= i_tap.jrst_n && ce && !i_tap.jshift;
        rg_shift    <= i_tap.jrst_n && ce && i_tap.jshift;
        rg_update   <= i_tap.jrst_n && rg_selected && i_tap.jupdate;
        rg_selected <= i_tap.jrst_n && !i_tap.jupdate && (rg_selected || ce);
    endrule

    rule r_tdo;
        if(chain == 1) i_tap.jtdo1(w_tdo);
        else i_tap.jtdo2(w_tdo);
    endrule

    rule r_tdo_unused;
        if(chain == 1) i_tap.jtdo2(0);
        else i_tap.jtdo1(0);
    endrule

    interface tck = clk_tck;

    interface JTAG_Ctrl_Up_ifc tap_ctrl;
        method update  = rg_update.crossed;
        method capture = rg_capture.crossed;
        method shift   = rg_shift.crossed;
        interface select = vec(rg_capture.crossed || rg_shift.crossed || rg_update.crossed);
    endinterface

    method tdi = i_tap.jtdi;
    method tdo = w_tdo._write;
endmodule

//target clocked by jtagg.tck
module connect_jtagg_to_target#(JTAGG_BlueJ_ifc jtagg, IJTAG_ifc target)(Empty);
    jtagConnect(jtagg.tap_ctrl, target.ctrl, 0);

    rule r_forward_jtag_data;
        target.tdi(jtagg.tdi);
        jtagg.tdo(target.tdo);
    endrule
endmodule

endpackage
