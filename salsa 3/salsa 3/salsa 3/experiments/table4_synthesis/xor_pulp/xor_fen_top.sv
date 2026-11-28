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
        if ((1 << BW) != B)
            $fatal(1, "B must be a power of two");

        if (BW != 4)
            $fatal(1, "XOR fold is written for 4-bit banks");

        if (W - BW != K)
            $fatal(1, "set = x >> 4 must be K bits wide");
    end
`endif

    logic          iv;
    logic          iw;
    logic [W-1:0]  ix;
    logic [DW-1:0] id;

    logic [K-1:0] c_tv;
    logic [HW-1:0] c_rv;

    chain_gen #(
        .K  (K),
        .HW (HW),
        .BW (BW)
    ) u_chain (
        .lo     (ix[K-1:0]),
        .hi     (ix[W-1:K]),
        .is_query(!iw),

        .tag_v  (c_tv),
        .tag_b  (),
        .tag_s  (),
        .reg_v  (c_rv)
    );

    logic [K*BW-1:0] c_lb;
    logic [K*K-1:0]  c_ls;

    always_comb begin

        for (int unsigned i = 0; i < K; i++) begin

            logic [W-1:0] x;

            x = {
                ix[W-1:K],
                ix[K-1:0] & ~((K'(1) << i) - 1'b1)
            };

            c_lb[i*BW +: BW] =
                  x[3:0]
                ^ x[7:4]
                ^ x[11:8]
                ^ x[15:12];

            c_ls[i*K +: K] = x[W-1:BW];

        end

    end

    logic             tv;
    logic             tw;
    logic             tfirst;

    logic [K-1:0]     pend;

    logic [K*BW-1:0] lb;
    logic [K*K-1:0]  ls;

    logic [HW-1:0]   t_rv;
    logic [HW-1:0]   t_hi;
    logic [DW-1:0]   t_d;

    logic [K-1:0]          xbar_req;
    logic [K-1:0][BW-1:0]  xbar_add;
    logic [K-1:0]          xbar_wen;
    logic [K-1:0][DW-1:0]  xbar_wdata;

    logic [K-1:0]          xbar_gnt;
    logic [K-1:0]          xbar_vld;
    logic [K-1:0][DW-1:0]  xbar_rdata;

    logic [B-1:0]          xbar_gnt_i;
    logic [B-1:0]          xbar_req_o;
    logic [B-1:0][DW-1:0]  xbar_wdata_o;

    logic [B-1:0][DW-1:0]  xbar_rdata_i;

    always_comb begin

        for (int unsigned i = 0; i < K; i++) begin

            xbar_req[i] = tv && pend[i];

            xbar_add[i] =
                lb[i*BW +: BW];

            xbar_wen[i] =
                tw;

            xbar_wdata[i] =
                t_d;

        end

    end

    assign xbar_gnt_i = '1;

    assign xbar_rdata_i = '0;

    xbar #(
        .NumIn        (K),
        .NumOut       (B),
        .ReqDataWidth (DW),
        .RespDataWidth(DW),
        .RespLat      (1),
        .WriteRespOn  (1'b0),
        .BroadCastOn  (1'b0),
        .ExtPrio      (1'b0)
    ) u_xbar (
        .clk_i   (clk),
        .rst_ni  (rst_n),

        .rr_i    ('0),

        .req_i   (xbar_req),
        .add_i   (xbar_add),
        .wen_i   (xbar_wen),
        .wdata_i (xbar_wdata),

        .gnt_o   (xbar_gnt),
        .vld_o   (xbar_vld),
        .rdata_o (xbar_rdata),

        .gnt_i   (xbar_gnt_i),
        .req_o   (xbar_req_o),
        .wdata_o (xbar_wdata_o),
        .rdata_i (xbar_rdata_i)
    );

    logic [B-1:0]   grant_bank_en;
    logic [B*K-1:0] grant_bank_set;

    always_comb begin

        grant_bank_en  = '0;
        grant_bank_set = '0;

        for (int unsigned i = 0; i < K; i++) begin

            if (xbar_gnt[i]) begin

                grant_bank_en[
                    xbar_add[i]
                ] = 1'b1;

                grant_bank_set[
                    xbar_add[i]*K +: K
                ] = ls[i*K +: K];

            end

        end

    end

    logic [K-1:0] remain;
    logic         t_last;
    logic         t_free;
    logic         i_adv;

    always_comb begin

        remain = pend & ~xbar_gnt;

        t_last = tv && (remain == '0);

        t_free = !tv || t_last;

        i_adv = iv && t_free;

    end

    assign q_ready = !iv || i_adv;

    always_ff @(posedge clk) begin

        if (!rst_n) begin

            iv    <= 1'b0;
            tv    <= 1'b0;
            pend  <= '0;

            iw    <= 1'b0;
            ix    <= '0;
            id    <= '0;

            tw    <= 1'b0;
            tfirst<= 1'b0;
            lb    <= '0;
            ls    <= '0;
            t_rv  <= '0;
            t_hi  <= '0;
            t_d   <= '0;

        end else begin

            if (q_valid && q_ready) begin

                iv <= 1'b1;
                iw <= q_is_write;
                ix <= q_idx;
                id <= q_data;

            end else if (i_adv) begin

                iv <= 1'b0;

            end

            if (i_adv) begin

                tv     <= 1'b1;
                tfirst <= 1'b1;

                pend   <= c_tv;

                lb     <= c_lb;
                ls     <= c_ls;

                t_rv   <= c_rv;
                t_hi   <= ix[W-1:K];

                tw     <= iw;
                t_d    <= id;

            end else if (tv) begin

                pend   <= remain;

                tfirst <= 1'b0;

                if (t_last)
                    tv <= 1'b0;

            end

        end

    end

    always_ff @(posedge clk) begin

        if (!rst_n) begin

            iss_valid   <= 1'b0;
            iss_last    <= 1'b0;
            iss_write   <= 1'b0;

            iss_bank_en <= '0;
            iss_bank_set<= '0;

            iss_reg_en  <= '0;
            iss_hi      <= '0;
            iss_data    <= '0;

        end else begin

            iss_valid =
                tv && (xbar_gnt != '0);

            iss_last =
                t_last;

            iss_write =
                tw;

            iss_bank_en =
                grant_bank_en;

            iss_bank_set =
                grant_bank_set;

            iss_reg_en =
                (tv && tfirst && (xbar_gnt != '0))
                    ? t_rv
                    : '0;

            iss_hi =
                t_hi;

            iss_data =
                t_d;

        end

    end

endmodule

`default_nettype wire
