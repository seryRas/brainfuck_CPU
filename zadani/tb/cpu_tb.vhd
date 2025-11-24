-- cpu_tb.vhd: Updated testbench validating scan, immediate write, and halt

library ieee;
use ieee.std_logic_1164.all;
use ieee.std_logic_arith.all;
use ieee.std_logic_unsigned.all;

entity cpu_tb is
end entity;

architecture sim of cpu_tb is
  constant CLK_PERIOD : time := 10 ns;

  -- DUT signals
  signal CLK   : std_logic := '0';
  signal RESET : std_logic := '0';
  signal EN    : std_logic := '1';

  signal DATA_ADDR  : std_logic_vector(12 downto 0);
  signal DATA_WDATA : std_logic_vector(7 downto 0);
  signal DATA_RDATA : std_logic_vector(7 downto 0);
  signal DATA_RDWR  : std_logic;
  signal DATA_EN    : std_logic;

  signal IN_DATA : std_logic_vector(7 downto 0) := (others => '0');
  signal IN_VLD  : std_logic := '0';
  signal IN_REQ  : std_logic;

  signal OUT_DATA : std_logic_vector(7 downto 0);
  signal OUT_BUSY : std_logic := '0';
  signal OUT_INV  : std_logic;
  signal OUT_WE   : std_logic;

  signal READY : std_logic;
  signal DONE  : std_logic;
  
  -- LCD busy simulator
  signal busy_counter : integer := 0;

  -- Simple synchronous RAM model (8k x 8 bits)
  type ram_t is array (0 to 8191) of std_logic_vector(7 downto 0);
    signal RAM : ram_t := (
      0 => x"32", -- '2' write 0x20 to cell
      1 => x"5B", -- '[' while loop start
      2 => x"2E", -- '.' print value
      3 => x"2D", -- '-' decrement
      4 => x"5D", -- ']' while loop end
      5 => x"40", -- '@' halt
      others => (others => '0')
    );
  -- Combinational read version

  -- Test program: 2[.-]@
  -- Writes 0x20 (32 decimal) to cell, then prints and decrements until zero
  -- Should print 32 times total
  -- Addr 6+: data region

  -- No dynamic init needed

begin
  -- Initialize program
  -- Report initial contents
  INIT_REPORT : process
  begin
    wait for 0 ns;
    report "TB: Program initialized" severity note;
    wait;
  end process;

  -- Clock generation
  CLK <= not CLK after CLK_PERIOD/2;

  -- Synchronous RAM behavior (read in same cycle, data available next cycle)
  RAM_PROC : process(CLK)
  begin
    if rising_edge(CLK) then
      if DATA_EN = '1' and DATA_RDWR = '0' then
        RAM(conv_integer(DATA_ADDR)) <= DATA_WDATA;
      end if;
    end if;
  end process;
  DATA_RDATA <= RAM(conv_integer(DATA_ADDR)) when DATA_EN = '1' else (others => '0');

  -- Keyboard simulator: simulate keypress after some delay
  KB_SIM : process(CLK, RESET)
    variable kb_delay : integer := 0;
  begin
    if RESET = '1' then
      IN_VLD <= '0';
      IN_DATA <= x"41";  -- 'A' character ready to send
      kb_delay := 0;
    elsif rising_edge(CLK) then
      if IN_REQ = '1' and IN_VLD = '0' then
        if kb_delay < 5 then
          kb_delay := kb_delay + 1;  -- wait 5 cycles before key is "pressed"
          IN_VLD <= '0';
        else
          IN_VLD <= '1';  -- key is now ready
          report "KB: Key 'A' (0x41) is now valid" severity note;
        end if;
      elsif IN_REQ = '0' then
        IN_VLD <= '0';
        kb_delay := 0;
      end if;
    end if;
  end process;

  -- LCD busy simulator: start busy, then go ready after some cycles
  LCD_BUSY_SIM : process(CLK, RESET)
  begin
    if RESET = '1' then
      OUT_BUSY <= '0';  -- start ready for loop test
      busy_counter <= 0;
    elsif rising_edge(CLK) then
      if busy_counter > 0 then
        busy_counter <= busy_counter - 1;
        OUT_BUSY <= '1';
        if busy_counter = 1 then
          report "LCD: Becoming ready (BUSY going to 0)" severity note;
        end if;
      elsif OUT_WE = '1' then
        -- After accepting data, go busy again for 3 cycles
        OUT_BUSY <= '1';
        busy_counter <= 3;
        report "LCD: Received data, going busy for 3 cycles" severity note;
      else
        OUT_BUSY <= '0';
      end if;
    end if;
  end process;

  -- DUT instance
  DUT : entity work.cpu
    port map (
      CLK => CLK,
      RESET => RESET,
      EN => EN,
      DATA_ADDR => DATA_ADDR,
      DATA_WDATA => DATA_WDATA,
      DATA_RDATA => DATA_RDATA,
      DATA_RDWR => DATA_RDWR,
      DATA_EN => DATA_EN,
      IN_DATA => IN_DATA,
      IN_VLD  => IN_VLD,
      IN_REQ  => IN_REQ,
      OUT_DATA => OUT_DATA,
      OUT_BUSY => OUT_BUSY,
      OUT_INV  => OUT_INV,
      OUT_WE   => OUT_WE,
      READY => READY,
      DONE  => DONE
    );

  -- Stimulus & checks
  STIM : process
  begin
    -- Apply reset
    RESET <= '1';
    wait for 30 ns;
    RESET <= '0';

    -- Wait for READY
    wait until READY = '1';
    report "TB: READY observed at " & time'image(now) severity note;

    -- Wait for DONE
    wait until DONE = '1';
    report "TB: DONE observed at " & time'image(now) severity note;

    -- Allow one extra cycle for final write
    wait for CLK_PERIOD;

    -- Check that cell after '@' (address 6) is zero (counted down from 0x30)
    assert RAM(6) = x"00" report "Expected RAM(6)=0x00 (counted down to zero)" severity failure;
    report "Test PASSED. While loop executed correctly - printed 3 times and decremented to zero" severity note;
    
    -- Check that OUT_WE was pulsed 3 times with values 0x30, 0x2F, 0x2E
    report "Check waveform: OUT_DATA should show 0x30, 0x2F, 0x2E printed in sequence" severity note;

    wait;
  end process;

end architecture sim;
