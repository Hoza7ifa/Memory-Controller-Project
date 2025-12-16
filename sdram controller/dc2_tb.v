`timescale 1ns / 1ps

module sdram_tb;
    reg clk, rst_n, rw_req, start_op;
    reg [22:0] addr_in;
    reg [15:0] data_in;
    wire [15:0] data_out;
    wire busy, data_valid;
    wire sdram_clk, sdram_cke, sdram_cs_n, sdram_ras_n, sdram_cas_n, sdram_we_n;
    wire [1:0] sdram_ba; 
    wire [12:0] sdram_addr;
    wire [15:0] sdram_dq;

    sdram_controller uut (
        .clk(clk), .rst_n(rst_n), .addr_in(addr_in), .data_in(data_in),
        .rw_req(rw_req), .start_op(start_op), .data_out(data_out), .busy(busy), .data_valid(data_valid),
        .sdram_clk(sdram_clk), .sdram_cke(sdram_cke), .sdram_cs_n(sdram_cs_n),
        .sdram_ras_n(sdram_ras_n), .sdram_cas_n(sdram_cas_n), .sdram_we_n(sdram_we_n),
        .sdram_ba(sdram_ba), .sdram_addr(sdram_addr), .sdram_dq(sdram_dq)
    );

    always #5 clk = ~clk;

    // Fake SDRAM Data Response
    reg [15:0] fake_data;
    reg drive_bus;
    assign sdram_dq = drive_bus ? fake_data : 16'bz;

    initial begin
        clk=0; rst_n=0; addr_in=0; data_in=0; rw_req=0; start_op=0; drive_bus=0;
        $display("--- Starting Page Mode Simulation ---");
        
        #20 rst_n=1; #100;

        // --- TEST 1: Cold Start (Row 0x10, Col 0x00) ---
        $display("[Time %0t] Test 1: Write to Row 0x10 (Cold Start)", $time);
        wait(!busy);
        addr_in = {2'b00, 13'h010, 8'h00}; // Bank 0, Row 16
        data_in = 16'hAAAA; rw_req = 1; start_op = 1;
        #10 start_op = 0;
        wait(!busy);

        // --- TEST 2: Page Hit (Row 0x10, Col 0x05) ---
        // Should be VERY FAST because Row 0x10 is already open!
        $display("[Time %0t] Test 2: Write to Row 0x10 (Page Hit - FAST)", $time);
        #20; 
        addr_in = {2'b00, 13'h010, 8'h05}; // Same Row, Different Col
        data_in = 16'hBBBB; rw_req = 1; start_op = 1;
        #10 start_op = 0;
        wait(!busy);

        // --- TEST 3: Page Miss (Row 0x20, Col 0x00) ---
        // Should be SLOW (Must Precharge 0x10, Activate 0x20)
        $display("[Time %0t] Test 3: Write to Row 0x20 (Page Miss - SLOW)", $time);
        #20;
        addr_in = {2'b00, 13'h020, 8'h00}; // Different Row
        data_in = 16'hCCCC; rw_req = 1; start_op = 1;
        #10 start_op = 0;
        
        wait(!busy); // Wait for the write to finish

        // --- TEST 4: Read from Row 0x20 (Page Hit) ---
        // We just wrote to Row 0x20. It should still be OPEN.
        // This read should be fast (no ACT/PRE overhead).
        $display("[Time %0t] Test 4: Read from Row 0x20 (Page Hit - READ)", $time);
        #20;
        addr_in = {2'b00, 13'h020, 8'h05}; // Same Row 0x20
        rw_req = 0; // Read Mode
        start_op = 1;
        #10 start_op = 0;

        // SIMULATE SDRAM RESPONSE:
        // 1. Wait for controller to send READ command (CS=0, RAS=1, CAS=0, WE=1)
        wait(sdram_cs_n == 0 && sdram_ras_n == 1 && sdram_cas_n == 0 && sdram_we_n == 1);
        
        // 2. Wait for CAS Latency (3 cycles = 30ns)
        #30;
        
        // 3. Drive data onto the bus
        fake_data = 16'hCAFE; 
        drive_bus = 1;
        #10; // Hold for 1 cycle
        drive_bus = 0;

        wait(!busy);
        $display("Read Data Valid: %b, Data: %h", data_valid, data_out);

        #100;
        $display("Simulation Complete.");
        $dumpflush;
        $finish;
    end

    initial begin
        $dumpfile("dc2.vcd");
        $dumpvars(0, sdram_tb);
    end
endmodule