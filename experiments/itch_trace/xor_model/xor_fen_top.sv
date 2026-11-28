`default_nettype none
module xor_fen_top #(
    parameter int unsigned W  = 16,
    parameter int unsigned K  = 12,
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
    output logic                   iss_last,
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
        if ((1 << BW) != B)  $fatal(1, "Bs must be a power of two");
        if (BW != 4)         $fatal(1, "XOR fold is written for 4-bit banks");
        if (W - BW != K)     $fatal(1, "set = x >> 4 must be K bits wide, like SALSA's");
    end
`endif

    logic          iv, iw;
    logic [W-1:0]  ix;
    logic [DW-1:0] id;

    logic             tv, tw, tfirst;
    logic [K-1:0]     pend;
    logic [K*BW-1:0]  lb;
    logic [K*K-1:0]   ls;
    logic [HW-1:0]    t_rv, t_hi;
    logic [DW-1:0]    t_d;

    logic [K-1:0]    c_tv;
    logic [HW-1:0]   c_rv;
    chain_gen #(.K(K), .HW(HW), .BW(BW)) u_chain (
        .lo(ix[K-1:0]), .hi(ix[W-1:K]), .is_query(!iw),
        .tag_v(c_tv), .tag_b(), .tag_s(), .reg_v(c_rv));

    logic [K*BW-1:0] c_lb;
    logic [K*K-1:0]  c_ls;
    always_comb
        for (int unsigned i = 0; i < K; i++) begin
            logic [W-1:0] x;
            x = {ix[W-1:K], ix[K-1:0] & ~((K'(1) << i) - 1'b1)};
            c_lb[i*BW +: BW] = x[3:0] ^ x[7:4] ^ x[11:8] ^ x[15:12];
            c_ls[i*K +: K]   = x[W-1:BW];
        end

    logic [B-1:0]   x_en;
    logic [B*K-1:0] x_set;
    logic [K-1:0]   served;
    always_comb begin
        served = '0;
        for (int unsigned b = 0; b < B; b++) begin
            x_en[b]         = 1'b0;
            x_set[b*K +: K] = '0;
            for (int unsigned i = 0; i < K; i++)
                if (tv && !x_en[b] && pend[i] && lb[i*BW +: BW] == BW'(b)) begin
                    x_en[b]         = 1'b1;
                    x_set[b*K +: K] = ls[i*K +: K];
                    served[i]       = 1'b1;
                end
        end
    end
    wire [K-1:0] remain = pend & ~served;
    wire         t_last = tv && (remain == '0);
    wire         t_free = !tv || t_last;
    wire         i_adv  = iv && t_free;

    assign q_ready = !iv || i_adv;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            iv <= 1'b0; tv <= 1'b0; pend <= '0;
        end else begin

            if (q_valid && q_ready) begin
                iv <= 1'b1; iw <= q_is_write; ix <= q_idx; id <= q_data;
            end else if (i_adv) begin
                iv <= 1'b0;
            end

            if (i_adv) begin
                tv <= 1'b1; tfirst <= 1'b1; pend <= c_tv;
                lb <= c_lb; ls <= c_ls; t_rv <= c_rv; t_hi <= ix[W-1:K];
                tw <= iw; t_d <= id;
            end else if (tv) begin
                pend   <= remain;
                tfirst <= 1'b0;
                if (t_last) tv <= 1'b0;
            end
        end
    end

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            iss_valid <= 1'b0; iss_last <= 1'b0; iss_bank_en <= '0; iss_reg_en <= '0;
        end else begin
            iss_valid   <= tv;
            iss_last    <= t_last;
            iss_bank_en <= x_en;
            iss_reg_en  <= (tv && tfirst) ? t_rv : '0;
        end
        iss_write    <= tw;
        iss_bank_set <= x_set;
        iss_hi       <= t_hi;
        iss_data     <= t_d;
    end
endmodule
`default_nettype wire
