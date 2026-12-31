module cocotb_iverilog_dump();
initial begin
    string dumpfile_path;    if ($value$plusargs("dumpfile_path=%s", dumpfile_path)) begin
        $dumpfile(dumpfile_path);
    end else begin
        $dumpfile("/Users/nameerjabara/Documents/6.205/stripe_scan/hdl/nameer/sim/sim_build/clear_engine.fst");
    end
    $dumpvars(0, clear_engine);
end
endmodule
