`default_nettype none
module salsa_fen_pull_top #(
    parameter int unsigned W  = 15,
    parameter int unsigned K  = 11,
    parameter int unsigned B  = 16,
    parameter int unsigned DW = 32
) (
    input  wire  logic             clk,
    input  wire  logic             rst_n,

    input  wire  logic             q_valid,
    input  wire  logic             q_is_write,
    input  wire  logic [W-1:0]     q_idx,
    input  wire  logic [DW-1:0]    q_data,
    output logic                   q_ready,

    output logic                   iss_valid,
    output logic                   iss_write,
    output logic [B-1:0]           iss_bank_en,
    output logic [B*K-1:0]         iss_bank_set,
    output logic [W-K-1:0]         iss_reg_en,
    output logic [W-K-1:0]         iss_hi,
    output logic [DW-1:0]          iss_data
);
    localparam int unsigned BW = $clog2(B);
    localparam int unsigned HW = W - K;

`ifndef SYNTHESIS
    initial begin
        if ((1 << BW) != B) $fatal(1, "B must be a power of two");
        if (K > B)          $fatal(1, "a chain has up to K banked nodes; need K <= B");
        if (HW != BW)       $fatal(1, "need W - K == log2(B) for an injective, balanced map");
    end
`endif

    assign q_ready = 1'b1;

    logic          iv, iw;
    logic [W-1:0]  ix;
    logic [DW-1:0] id;
    always_ff @(posedge clk) begin
        if (!rst_n) iv <= 1'b0; else iv <= q_valid;
        iw <= q_is_write; ix <= q_idx; id <= q_data;
    end

    localparam int unsigned CW = $clog2(K + 1);
    logic [K-1:0]    c_tv;
    logic [K*CW-1:0] c_ts;
    logic [HW-1:0]   c_rv;
    chain_gen #(.K(K), .HW(HW), .BW(BW)) u_chain (
        .lo(ix[K-1:0]), .hi(ix[W-1:K]), .is_query(!iw),
        .tag_v(c_tv), .tag_b(), .tag_s(c_ts), .reg_v(c_rv));
    wire [CW-1:0] c_pc = c_ts[0 +: CW];
    wire [BW-1:0] c_c  = BW'(ix[W-1:K]);

    logic            tv, tw;
    logic [K-1:0]    t_tv, t_lo;
    logic [K*CW-1:0] t_ts;
    logic [CW-1:0]   t_pc;
    logic [BW-1:0]   t_c;
    logic [HW-1:0]   t_rv, t_hi;
    logic [DW-1:0]   t_d;
    always_ff @(posedge clk) begin
        if (!rst_n) tv <= 1'b0; else tv <= iv;
        t_tv <= iv ? c_tv : '0;
        t_rv <= iv ? c_rv : '0;
        t_ts <= c_ts;
        t_pc <= c_pc;
        t_c  <= c_c;
        t_lo <= ix[K-1:0];
        t_hi <= ix[W-1:K];
        tw   <= iw;
        t_d  <= id;
    end

    logic [B-1:0]   x_en;
    logic [B*K-1:0] x_set;
    always_comb
        for (int unsigned b = 0; b < B; b++) begin
            logic [BW-1:0] r;
            r = BW'(b) - t_c;
            x_en[b] = tv && (r != '0) && (CW'(r) <= t_pc) && (!tw || CW'(r) == t_pc);
            for (int unsigned j = 0; j < K; j++)
                x_set[b*K + j] = t_lo[j] && (t_ts[j*CW +: CW] <= CW'(r));
            if (!x_en[b]) x_set[b*K +: K] = '0;
        end

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            iss_valid <= 1'b0; iss_bank_en <= '0; iss_reg_en <= '0;
        end else begin
            iss_valid   <= tv;
            iss_bank_en <= x_en;
            iss_reg_en  <= t_rv;
        end
        iss_write    <= tw;
        iss_bank_set <= x_set;
        iss_hi       <= t_hi;
        iss_data     <= t_d;
    end

endmodule

`default_nettype wire
