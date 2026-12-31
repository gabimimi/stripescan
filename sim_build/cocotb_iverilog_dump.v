module cocotb_iverilog_dump();
initial begin
    string dumpfile_path;    if ($value$plusargs("dumpfile_path=%s", dumpfile_path)) begin
        $dumpfile(dumpfile_path);
    end else begin
        $dumpfile("/Users/issaodeh/Desktop/fa26-6205-team50/sim_build/point_store.fst");
    end
    $dumpvars(0, point_store);
end
endmodule
