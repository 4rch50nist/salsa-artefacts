`default_nettype none

module prefix_popcount #(
    parameter int unsigned N  = 11,
    parameter int unsigned CW = $clog2(N + 1)
) (
    input  wire  logic [N-1:0]      v,
    output logic [(N+1)*CW-1:0]     pcb
);
    localparam int unsigned LV = (N > 1) ? $clog2(N) : 1;
    logic [CW-1:0] s [0:LV][0:N-1];

    always_comb begin
        for (int unsigned i = 0; i < N; i++) s[0][i] = CW'(v[i]);
        for (int unsigned l = 0; l < LV; l++)
            for (int unsigned i = 0; i < N; i++)
                if ((i >> l) & 1)
                    s[l+1][i] = s[l][i] + s[l][((i >> l) << l) - 1];
                else
                    s[l+1][i] = s[l][i];
        pcb[CW-1:0] = '0;
        for (int unsigned i = 0; i < N; i++)
            pcb[(i+1)*CW +: CW] = s[LV][i];
    end
endmodule

module chain_gen #(
    parameter int unsigned K  = 11,
    parameter int unsigned HW = 4,
    parameter int unsigned BW = 4,
    parameter int unsigned CW = $clog2(K + 1)
) (
    input  wire  logic [K-1:0]      lo,
    input  wire  logic [HW-1:0]     hi,
    input  wire  logic              is_query,
    output logic [K-1:0]            tag_v,
    output logic [K*BW-1:0]         tag_b,
    output logic [K*CW-1:0]         tag_s,
    output logic [HW-1:0]           reg_v
);

    logic [K-1:0]          lo_r;
    logic [(K+1)*CW-1:0]   pcb_r;
    always_comb for (int unsigned i = 0; i < K; i++) lo_r[i] = lo[K-1-i];
    prefix_popcount #(.N(K), .CW(CW)) u_pc (.v(lo_r), .pcb(pcb_r));

    wire [K-1:0]  lo_low = lo & (~lo + 1'b1);
    wire [HW-1:0] hi_low = hi & (~hi + 1'b1);

    always_comb begin
        for (int unsigned i = 0; i < K; i++) begin
            tag_v[i]           = is_query ? lo[i] : lo_low[i];
            tag_b[i*BW +: BW]  = BW'(pcb_r[(K-i)*CW +: CW]) + BW'(hi);
            tag_s[i*CW +: CW]  = pcb_r[(K-i)*CW +: CW];
        end

        reg_v = is_query ? hi : ((lo == '0) ? hi_low : '0);
    end
endmodule

module salsa_fen_pull_top #(
    parameter int unsigned W  = 15,
    parameter int unsigned K  = 11,
    parameter int unsigned B  = 16,
    parameter int unsigned DW = 32,
    parameter bit          IN_REG  = 1'b1,
    parameter bit          ISS_REG = 1'b1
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
    if (IN_REG) begin : g_in_reg
        always_ff @(posedge clk) begin
            if (!rst_n) iv <= 1'b0; else iv <= q_valid;
            iw <= q_is_write; ix <= q_idx; id <= q_data;
        end
    end else begin : g_in_wire
        assign iv = q_valid && rst_n;
        assign iw = q_is_write;
        assign ix = q_idx;
        assign id = q_data;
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

    if (ISS_REG) begin : g_iss_reg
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
    end else begin : g_iss_wire
        assign iss_valid    = tv;
        assign iss_bank_en  = x_en;
        assign iss_reg_en   = tv ? t_rv : '0;
        assign iss_write    = tw;
        assign iss_bank_set = x_set;
        assign iss_hi       = t_hi;
        assign iss_data     = t_d;
    end

endmodule

`default_nettype wire
