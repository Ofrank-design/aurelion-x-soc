// Async-assert, sync-deassert reset synchronizer (2 flops).
module reset_sync (
    input  logic clk,
    input  logic arst_n,
    output logic srst_n
);
    logic [1:0] q;
    always_ff @(posedge clk or negedge arst_n)
        if (!arst_n) q <= 2'b00; else q <= {q[0], 1'b1};
    assign srst_n = q[1];
endmodule
