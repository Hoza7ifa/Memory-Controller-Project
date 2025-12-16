module sdram_controller (
    input clk, rst_n,
    input [22:0] addr_in, input [15:0] data_in, input rw_req, start_op,
    output reg [15:0] data_out, output reg busy, data_valid,
    output reg sdram_clk, sdram_cke, sdram_cs_n, sdram_ras_n, sdram_cas_n, sdram_we_n,
    output reg [1:0] sdram_ba, output reg [12:0] sdram_addr, inout [15:0] sdram_dq
);

    // 1. Parameters
    localparam CMD_NOP=4'b0111, CMD_ACT=4'b0011, CMD_RD=4'b0101, CMD_WR=4'b0100, CMD_PRE=4'b0010, CMD_REF=4'b0001;
    localparam T_RCD=2, T_CL=3, T_RP=2, T_REF=780, T_RFC=6;
    localparam IDLE=0, ACT=1, READ=2, WRITE=3, PRE=4, REF=5;

    reg [2:0] state;
    reg [9:0] timer, ref_ctr;
    reg ref_req, dq_oe;
    reg [15:0] dq_out;

    // --- NEW: Open Row Tracking Registers ---
    reg row_open;           // 1 = A row is currently open
    reg [1:0] active_bank;  // The bank currently open
    reg [12:0] active_row;  // The row currently open
    
    // --- NEW: Internal Flag for Page Miss ---
    reg miss_req;           // 1 = We are precharging because of a Page Miss

    // 2. Address Decomposition
    wire [1:0]  req_bank = addr_in[22:21];
    wire [12:0] req_row  = addr_in[20:8];
    wire [12:0] req_col  = {5'b0, addr_in[7:0]}; 

    assign sdram_dq = dq_oe ? dq_out : 16'bz;
    always @(posedge clk) sdram_clk <= ~clk; 

    // 3. Main Controller
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state <= IDLE; {timer, ref_ctr} <= 0; {ref_req, busy, dq_oe} <= 0;
            {sdram_cs_n, sdram_ras_n, sdram_cas_n, sdram_we_n} <= CMD_NOP; 
            sdram_cke <= 1; row_open <= 0; miss_req <= 0;
        end else begin
            
            // Refresh Timer
            ref_ctr <= ref_ctr + 1;
            if (ref_ctr >= T_REF) begin ref_ctr <= 0; ref_req <= 1; end
            if (state == REF) ref_req <= 0;

            {sdram_cs_n, sdram_ras_n, sdram_cas_n, sdram_we_n} <= CMD_NOP;
            data_valid <= 0;

            case (state)
                IDLE: begin
                    timer <= 0; dq_oe <= 0; miss_req <= 0;
                    
                    // --- Priority 1: Refresh ---
                    if (ref_req) begin
                        busy <= 1;
                        if (row_open) state <= PRE; 
                        else state <= REF;
                    end
                    // --- Priority 2: CPU Operation ---
                    else if (start_op) begin
                        busy <= 1;
                        
                        // Scenario A: Page Hit (Fastest)
                        if (row_open && (req_bank == active_bank) && (req_row == active_row)) begin
                            state <= rw_req ? WRITE : READ;
                        end
                        // Scenario B: Page Miss (Different Row Open)
                        else if (row_open) begin
                            state <= PRE; // Close old row first
                            miss_req <= 1; // REMEMBER THIS WAS A MISS
                        end
                        // Scenario C: Cold Start (No Row Open)
                        else begin
                            state <= ACT; // Open new row
                        end
                    end
                    else begin
                        busy <= 0;
                    end
                end

                ACT: begin 
                    if (timer == 0) begin
                        {sdram_cs_n, sdram_ras_n, sdram_cas_n, sdram_we_n} <= CMD_ACT;
                        sdram_ba <= req_bank; sdram_addr <= req_row;
                        
                        // Track the open row
                        active_bank <= req_bank;
                        active_row <= req_row;
                        row_open <= 1;
                    end
                    timer <= timer + 1;
                    if (timer == T_RCD) begin
                        timer <= 0; state <= rw_req ? WRITE : READ;
                    end
                end

                READ: begin 
                    if (timer == 0) begin
                        {sdram_cs_n, sdram_ras_n, sdram_cas_n, sdram_we_n} <= CMD_RD;
                        sdram_ba <= active_bank; sdram_addr <= req_col;
                    end
                    timer <= timer + 1;
                    if (timer == T_CL) begin
                        data_out <= sdram_dq; data_valid <= 1;
                        timer <= 0; 
                        state <= IDLE; // Return to IDLE, Keep Row Open!
                    end
                end

                WRITE: begin 
                    dq_oe <= 1;
                    if (timer == 0) begin
                        {sdram_cs_n, sdram_ras_n, sdram_cas_n, sdram_we_n} <= CMD_WR;
                        sdram_ba <= active_bank; sdram_addr <= req_col; dq_out <= data_in;
                    end
                    timer <= timer + 1;
                    if (timer >= 2) begin 
                        timer <= 0; 
                        state <= IDLE; // Return to IDLE, Keep Row Open!
                        dq_oe <= 0;
                    end
                end

                PRE: begin 
                    if (timer == 0) begin
                        {sdram_cs_n, sdram_ras_n, sdram_cas_n, sdram_we_n} <= CMD_PRE;
                        sdram_addr[10] <= 1; // Precharge All
                        row_open <= 0;       // Mark row as closed
                    end
                    timer <= timer + 1;
                    if (timer == T_RP) begin
                        timer <= 0; 
                        
                        // Logic Check: Why did we Precharge?
                        if (ref_req && !miss_req) begin
                            // If it was just for maintenance, go to Refresh
                            state <= REF;
                        end
                        else if (start_op || miss_req) begin 
                            // If it was a Page Miss (miss_req) OR a new command came in
                            state <= ACT; 
                            miss_req <= 0; // Clear the flag
                        end
                        else begin
                            state <= IDLE;
                        end
                    end
                end

                REF: begin 
                    if (timer == 0) {sdram_cs_n, sdram_ras_n, sdram_cas_n, sdram_we_n} <= CMD_REF;
                    timer <= timer + 1;
                    if (timer == T_RFC) state <= IDLE;
                end
            endcase
        end
    end
endmodule