package TestLatticeJTAG;

import StmtFSM :: *;
import Clocks :: *;

import TestHelper :: *;

import JTAG_Types :: *;
import JTAG_Reg :: *;
import JTAG_Lattice :: *;
import JTAG_TB :: *;

interface JTAGGPads_ifc;
    method Action  tck(Bit#(1) b);
    method Action  tms(Bit#(1) b);
    method Action  tdi(Bit#(1) b);
    method Bit#(1) tdo;
endinterface

//pads of the JTAGG simulation model (test/models), found by the model under the instance name jtagg_pads
import "BVI" JTAGGPads =
module mkJTAGGPads(JTAGGPads_ifc);
    default_clock clk(CLK);
    default_reset no_reset;
    method tck(TCK_IN) enable((*inhigh*) EN_tck);
    method tms(TMS_IN) enable((*inhigh*) EN_tms);
    method tdi(TDI_IN) enable((*inhigh*) EN_tdi);
    method TDO_OUT tdo;
    schedule (tck, tms, tdi, tdo) CF (tck, tms, tdi, tdo);
endmodule

/*
 * Hard TAP model -> mkJTAGG_BlueJ (ER1, LUT delayed TCK) -> 32 bit BlueJ register whose captured value is the last
 * update. Each scan returns the data shifted in by the scan before, so capture, shift, TDO timing and update are all
 * checked. A scan of the other user chain must leave the register untouched.
 */
(* synthesize *)
module [Module] mkTestLatticeJTAG(TestHandler);
    JTAGGPads_ifc   jtagg_pads <- mkJTAGGPads;
    Reg#(Bit#(1))   rg_tck     <- mkReg(0);
    Reg#(Bit#(1))   rg_tms     <- mkReg(1);
    Reg#(Bit#(1))   rg_tdi     <- mkReg(0);
    Wire#(Bit#(1))  w_tdo      <- mkDWire(0);
    Reg#(Bit#(32))  rg_out     <- mkReg(0);

    rule r_pads;
        jtagg_pads.tck(rg_tck);
        jtagg_pads.tms(rg_tms);
        jtagg_pads.tdi(rg_tdi);
        w_tdo <= jtagg_pads.tdo;
    endrule

    Reset                   rst_sys  <- exposeCurrentReset;
    JTAGG_BlueJ_ifc         i_jtagg  <- mkJTAGG_BlueJ(1, 8);
    Reset                   rst_tck  <- mkAsyncReset(2, rst_sys, i_jtagg.tck);
    Reg#(Bit#(32))          rg_value <- mkReg('hc0deaffe, clocked_by i_jtagg.tck, reset_by rst_tck);
    JTAG_Reg_ifc#(Bit#(32)) i_target <- mkJTAGReg(rg_value, clocked_by i_jtagg.tck, reset_by rst_tck);

    connect_jtagg_to_target(i_jtagg, i_target.scan);

    rule r_update (i_target.wr_o);
        rg_value <= i_target.reg_o;
    endrule

    function Stmt scan(Bit#(32) data, Bit#(32) expected) = seq
        jtag_dr_ret_del(rg_tck, rg_tms, rg_tdi, w_tdo, data, rg_out, 0);
        if(rg_out != expected) seq
            $display("ERROR: ER1 scan returned %h, expected %h", rg_out, expected);
            $finish(1);
        endseq
    endseq;

    Stmt s = seq
        jtag_reset(rg_tck, rg_tms, rg_tdi);
        jtag_idle(rg_tck, rg_tms, rg_tdi, 4);
        jtag_ir(rg_tck, rg_tms, rg_tdi, c_INSTR_ER1);
        scan('h12345678, 'hc0deaffe);
        scan('h8badf00d, 'h12345678);
        jtag_ir(rg_tck, rg_tms, rg_tdi, c_INSTR_ER2);
        jtag_dr(rg_tck, rg_tms, rg_tdi, 32'hffffffff);
        jtag_ir(rg_tck, rg_tms, rg_tdi, c_INSTR_ER1);
        scan('h0, 'h8badf00d);
        $display("PASS: JTAGG ER1 capture, shift, update and chain selection");
    endseq;

    FSM f <- mkFSM(s);
    method go = f.start;
    method done = f.done;
endmodule

endpackage
