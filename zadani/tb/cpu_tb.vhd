-- cpu_tb.vhd: Updated testbench validating scan, immediate write, and halt

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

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

  -- Simple synchronous RAM model (8k x 8 bits)
  type ram_t is array (0 to 8191) of std_logic_vector(7 downto 0);
    signal RAM : ram_t := (
      0 => x"2B", -- '+'
      1 => x"35", -- '5'
      2 => x"40", -- '@'
      others => (others => '0')
    );
  -- Combinational read version

  -- Test program layout:
  -- Addr 0: '+'  (0x2B) increment cell at PTR (after scan)
  -- Addr 1: '5'  (0x35) immediate write 0x50 to same cell
  -- Addr 2: '@'  (0x40) delimiter + halt instruction
  -- Addr 3+: data region (target cell for operations)

  -- No dynamic init needed

begin
  -- Initialize program
  -- Report initial contents
  INIT_REPORT : process
  begin
    wait for 0 ns;
    report "TB: RAM(0)=" & to_hstring(RAM(0)) & " RAM(1)=" & to_hstring(RAM(1)) & " RAM(2)=" & to_hstring(RAM(2)) severity note;
    wait;
  end process;

  -- Clock generation
  CLK <= not CLK after CLK_PERIOD/2;

  -- Synchronous RAM behavior (read in same cycle, data available next cycle)
  RAM_PROC : process(CLK)
  begin
    if rising_edge(CLK) then
      if DATA_EN = '1' and DATA_RDWR = '0' then
        RAM(to_integer(unsigned(DATA_ADDR))) <= DATA_WDATA;
      end if;
    end if;
  end process;
  DATA_RDATA <= RAM(to_integer(unsigned(DATA_ADDR))) when DATA_EN = '1' else (others => '0');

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

    -- Check that cell after '@' (address 3) holds 0x50 from immediate write
    assert RAM(3) = x"50" report "Expected RAM(3)=0x50, got 0x" & to_hstring(RAM(3)) severity failure;
    report "Test PASSED. RAM(3)=0x" & to_hstring(RAM(3)) severity note;

    wait;
  end process;

end architecture sim;
