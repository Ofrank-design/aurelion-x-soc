package aurelion_util_pkg;
    // Byte-lane merge of a write into a 32-bit register.
    function automatic logic [31:0] merge32(input logic [31:0] old, input logic [31:0] nw, input logic [3:0] s);
        merge32 = { s[3] ? nw[31:24] : old[31:24], s[2] ? nw[23:16] : old[23:16],
                    s[1] ? nw[15:8]  : old[15:8],  s[0] ? nw[7:0]   : old[7:0] };
    endfunction
endpackage
