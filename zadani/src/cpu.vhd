-- cpu.vhd: Simple 8-bit CPU (BrainFuck interpreter)
-- Copyright (C) 2025 Brno University of Technology,
--                    Faculty of Information Technology
-- Author(s): jmeno <login AT stud.fit.vutbr.cz>
--
library ieee;
use ieee.std_logic_1164.all;
use ieee.std_logic_arith.all;
use ieee.std_logic_unsigned.all;

-- ----------------------------------------------------------------------------
--                        Entity declaration
-- ----------------------------------------------------------------------------
entity cpu is
 port (
   CLK   : in std_logic;  -- hodinovy signal
   RESET : in std_logic;  -- asynchronni reset procesoru
   EN    : in std_logic;  -- povoleni cinnosti procesoru
 
   -- synchronni pamet RAM
   DATA_ADDR  : out std_logic_vector(12 downto 0); -- adresa do pameti
   DATA_WDATA : out std_logic_vector(7 downto 0); -- mem[DATA_ADDR] <- DATA_WDATA pokud DATA_EN='1'
   DATA_RDATA : in std_logic_vector(7 downto 0);  -- DATA_RDATA <- ram[DATA_ADDR] pokud DATA_EN='1'
   DATA_RDWR  : out std_logic;                    -- cteni (1) / zapis (0)
   DATA_EN    : out std_logic;                    -- povoleni cinnosti
   
   -- vstupni port
   IN_DATA   : in std_logic_vector(7 downto 0);   -- IN_DATA <- stav klavesnice pokud IN_VLD='1' a IN_REQ='1'
   IN_VLD    : in std_logic;                      -- data platna
   IN_REQ    : out std_logic;                     -- pozadavek na vstup data
   
   -- vystupni port
   OUT_DATA : out  std_logic_vector(7 downto 0);  -- zapisovana data
   OUT_BUSY : in std_logic;                       -- LCD je zaneprazdnen (1), nelze zapisovat
   OUT_INV  : out std_logic;                      -- pozadavek na aktivaci inverzniho zobrazeni (1)
   OUT_WE   : out std_logic;                      -- LCD <- OUT_DATA pokud OUT_WE='1' a OUT_BUSY='0'

   -- stavove signaly
   READY    : out std_logic;                      -- hodnota 1 znamena, ze byl procesor inicializovan
   DONE     : out std_logic                       -- hodnota 1 znamena, ze procesor ukoncil vykonavani programu (narazil na instrukci halt)
 );
end cpu;


-- ----------------------------------------------------------------------------
--                      Architecture declaration
-- ----------------------------------------------------------------------------
architecture behavioral of cpu is
  signal PTR : std_logic_vector(12 downto 0) := (others => '0');
  signal PTR_INC, PTR_DEC, PTR_LOAD : std_logic;
  signal PTR_LOAD_VAL : std_logic_vector(12 downto 0);
  --PC signals
  signal PC : std_logic_vector(12 downto 0) := (others => '0');
  signal PC_INC, PC_DEC : std_logic;
  -- separate scan counter to locate '@'
  signal SCAN_PC : std_logic_vector(12 downto 0) := (others => '0');
  signal SCAN_INC : std_logic;
  constant RDATA1 : std_logic_vector(7 downto 0) := "00000001";


  --MX1 signal
  signal SEL : std_logic;
  signal ADDR_SCAN_MODE : std_logic; -- '1' when scanning for '@'

  --MX2 signal
  signal SEL2 : std_logic_vector(1 downto 0);
  signal IMMEDIATE : std_logic_vector(7 downto 0);

  --CNT signals
  signal CNT_INC, CNT_DEC : std_logic;
  signal CNT_OUT : std_logic_vector(13 downto 0);
  constant COUT1 : std_logic_vector(13 downto 0) := "00000000000001";


  --FSM
  type cpu_state is (
    S_RESET,
    S_FIND_SETUP, S_FIND_SAMPLE,
    S_FETCH_SETUP, S_FETCH_SAMPLE, S_DECODE,
    S_DATA_INC_R, S_DATA_INC_W,
    S_DATA_DEC_R, S_DATA_DEC_W,



    S_CELL_READ, S_CELL_SAMPLE, S_CELL_WRITE,
    S_IMM_WRITE,
    S_OUT_WAIT, S_OUT_PULSE,
    S_IN_REQ, S_IN_WAIT, S_IN_WRITE,
    S_SCAN_F_SETUP, S_SCAN_F_SAMPLE,
    S_SCAN_B_SETUP, S_SCAN_B_SAMPLE,
    S_HALT
  );

  signal OP_CODE : std_logic_vector(7 downto 0);
  constant AT_CHAR : std_logic_vector(7 downto 0) := x"40";

  signal current_state : cpu_state := S_RESET;

  begin
  -- pri tvorbe kodu reflektujte rady ze cviceni INP, zejmena mejte na pameti, ze 
  --   - nelze z vice procesu ovladat stejny signal,
  --   - je vhodne mit jeden proces pro popis jedne hardwarove komponenty, protoze pak
  --      - u synchronnich komponent obsahuje sensitivity list pouze CLK a RESET a 
  --      - u kombinacnich komponent obsahuje sensitivity list vsechny ctene signaly. 


  -- PC

    PROCESS_PC : process(CLK, RESET)
    begin
      if RESET = '1' then
        PC <= (others => '0');
      elsif rising_edge(CLK) then
        if EN = '1' then
          if PC_INC = '1' then
            PC <= PC + 1;
          elsif PC_DEC = '1' then
            PC <= PC - 1;
          end if;
        end if;
      end if;
    end process;

  PROCESS_SCAN_PC : process(CLK, RESET)
  begin
    if RESET = '1' then
      SCAN_PC <= (others => '0');
    elsif rising_edge(CLK) then
      if EN = '1' then
        if SCAN_INC = '1' then
          SCAN_PC <= SCAN_PC + 1;
        end if;
      end if;
    end if;
  end process;
    
  --MX1 (address selection) - rewritten as combinational process for GHDL compatibility
  ADDRESS_SELECT : process(SCAN_PC, PC, PTR, ADDR_SCAN_MODE, SEL)
  begin
    if ADDR_SCAN_MODE = '1' then
      DATA_ADDR <= SCAN_PC;
    elsif SEL = '0' then
      DATA_ADDR <= PC;
    else
      DATA_ADDR <= PTR;
    end if;
  end process;

  --MX2
    with SEL2 select
      DATA_WDATA <= IN_DATA               when "00",
                    DATA_RDATA + RDATA1   when "01",
                    DATA_RDATA - RDATA1   when "10",
                    IMMEDIATE             when others;

  --CNT
    PROCESS_COUT : process(CLK, RESET)
    begin
      if RESET = '1' then
        CNT_OUT <= (others => '0');
      elsif rising_edge(CLK) then
        if CNT_INC = '1' then
          CNT_OUT <= CNT_OUT + COUT1;
        elsif CNT_DEC = '1' then
          CNT_OUT <= CNT_OUT - COUT1;
        end if;
      end if;
    end process;
  
  --PTR
    PROCESS_PTR : process(CLK, RESET)
    begin
      if RESET = '1' then
        PTR <= (others => '0');
      elsif rising_edge(CLK) then
        if EN = '1' then
          if PTR_LOAD = '1' then
            PTR <= PTR_LOAD_VAL; -- dynamic address immediately after '@'
          elsif PTR_INC = '1' then
            if PTR = "1111111111111" then
              PTR <= (others => '0');
            else
              PTR <= PTR + 1;
            end if;
          elsif PTR_DEC = '1' then
            if PTR = "0000000000000" then
              PTR <= "1111111111111"; -- wrap to last address 8191
            else
              PTR <= PTR - 1;
            end if;
          end if;
        end if;
      end if;
    end process;

  --FSM
    FSM : process (CLK, RESET)
    begin
      if RESET = '1' then
        current_state <= S_RESET;
        READY <= '0';
        DONE  <= '0';
        PC_INC <= '0'; PC_DEC <= '0'; SCAN_INC <= '0';
        SEL <= '0'; SEL2 <= (others => '0');
        DATA_EN <= '0'; DATA_RDWR <= '1';
        OUT_WE <= '0'; IN_REQ <= '0'; OUT_INV <= '0';
        PTR_LOAD <= '0'; PTR_INC <= '0'; PTR_DEC <= '0';
        ADDR_SCAN_MODE <= '0';
      
      elsif rising_edge(CLK) then
        -- clear one-cycle control pulses
        PC_INC <= '0'; PC_DEC <= '0'; SCAN_INC <= '0';
        PTR_INC <= '0'; PTR_DEC <= '0'; PTR_LOAD <= '0';
        OUT_WE <= '0'; IN_REQ <= '0';
        DATA_EN <= '0';
        SEL2 <= "00";  -- default: pass IN_DATA unless overridden
        -- keep ADDR_SCAN_MODE latched during scan phase

        case current_state is
          when S_RESET =>
            if EN = '1' then
              current_state <= S_FIND_SETUP;
            end if;
          when S_FIND_SETUP =>
            ADDR_SCAN_MODE <= '1';
            DATA_RDWR <= '1';
            DATA_EN   <= '1';
            current_state <= S_FIND_SAMPLE;
          when S_FIND_SAMPLE =>
            ADDR_SCAN_MODE <= '1'; -- hold scan mode active while sampling
            DATA_EN <= '1';        -- keep memory enabled during sample
            DATA_RDWR <= '1';
            if DATA_RDATA = AT_CHAR then
              READY <= '1';
              report "CPU: READY asserted (found '@' at address " & integer'image(conv_integer(SCAN_PC)) & ")" severity note;
              PTR_LOAD <= '1';
              PTR_LOAD_VAL <= SCAN_PC + 1; -- ptr points to cell after '@'
              ADDR_SCAN_MODE <= '0'; -- release scan mode, switch to PC/PTR addressing
              current_state <= S_FETCH_SETUP; -- begin execution with PC at 0
            else
              SCAN_INC <= '1';
              if conv_integer(SCAN_PC) < 16 then
                report "CPU: scanning address " & integer'image(conv_integer(SCAN_PC)) & 
                       " value=0x" & integer'image(conv_integer(DATA_RDATA)) severity note;
              end if;
              current_state <= S_FIND_SETUP;
            end if;
          when S_FETCH_SETUP =>
            SEL <= '0';
            DATA_EN <= '1';
            DATA_RDWR <= '1';  
            current_state <= S_FETCH_SAMPLE;
          when S_FETCH_SAMPLE =>
            OP_CODE <= DATA_RDATA;
            current_state <= S_DECODE;
            
          when S_DECODE =>
            case OP_CODE is
              when x"3E" =>
                PTR_INC <= '1';
                PC_INC <= '1';
                current_state <= S_FETCH_SETUP;
              
              when x"3C" =>
                PTR_DEC <= '1';
                PC_INC <= '1';
                current_state <= S_FETCH_SETUP;

              when x"2B" =>
                current_state <= S_DATA_INC_R;
              
              when x"2D" =>
                current_state <= S_DATA_DEC_R;

              -- Immediate hex write 0-9 (0x30-0x39)
              when x"30" => IMMEDIATE <= x"00"; current_state <= S_IMM_WRITE; -- '0'
              when x"31" => IMMEDIATE <= x"10"; current_state <= S_IMM_WRITE; -- '1'
              when x"32" => IMMEDIATE <= x"20"; current_state <= S_IMM_WRITE; -- '2'
              when x"33" => IMMEDIATE <= x"30"; current_state <= S_IMM_WRITE; -- '3'
              when x"34" => IMMEDIATE <= x"40"; current_state <= S_IMM_WRITE; -- '4'
              when x"35" => IMMEDIATE <= x"50"; current_state <= S_IMM_WRITE; -- '5'
              when x"36" => IMMEDIATE <= x"60"; current_state <= S_IMM_WRITE; -- '6'
              when x"37" => IMMEDIATE <= x"70"; current_state <= S_IMM_WRITE; -- '7'
              when x"38" => IMMEDIATE <= x"80"; current_state <= S_IMM_WRITE; -- '8'
              when x"39" => IMMEDIATE <= x"90"; current_state <= S_IMM_WRITE; -- '9'

              -- Immediate hex write A-F (0x41-0x46)
              when x"41" => IMMEDIATE <= x"A0"; current_state <= S_IMM_WRITE; -- 'A'
              when x"42" => IMMEDIATE <= x"B0"; current_state <= S_IMM_WRITE; -- 'B'
              when x"43" => IMMEDIATE <= x"C0"; current_state <= S_IMM_WRITE; -- 'C'
              when x"44" => IMMEDIATE <= x"D0"; current_state <= S_IMM_WRITE; -- 'D'
              when x"45" => IMMEDIATE <= x"E0"; current_state <= S_IMM_WRITE; -- 'E'
              when x"46" => IMMEDIATE <= x"F0"; current_state <= S_IMM_WRITE; -- 'F'

              when AT_CHAR =>
                DONE <= '1';
                report "CPU: DONE asserted (halt '@' encountered at PC=" & integer'image(conv_integer(PC)) & ")" severity note;
                current_state <= S_HALT;
              
              when others => 
                PC_INC <= '1';
                current_state <= S_FETCH_SETUP;
            end case;
          
          when S_DATA_INC_R =>
            SEL <= '1';
            DATA_EN <= '1';
            DATA_RDWR <= '1'; 
            current_state <= S_DATA_INC_W;
          
          when S_DATA_INC_W =>
            SEL <= '1';
            DATA_EN <= '1';
            DATA_RDWR <= '0';
            PC_INC <= '1';
            SEL2 <= "01";
            current_state <= S_FETCH_SETUP;

          when S_DATA_DEC_R =>
            SEL <= '1';
            DATA_EN <= '1';
            DATA_RDWR <= '1'; 
            current_state <= S_DATA_DEC_W;
          
          when S_DATA_DEC_W =>
            SEL <= '1';
            DATA_EN <= '1';
            DATA_RDWR <= '0';
            PC_INC <= '1';
            SEL2 <= "10";
            current_state <= S_FETCH_SETUP;

          when S_IMM_WRITE =>
            SEL <= '1';
            DATA_EN <= '1';
            DATA_RDWR <= '0';
            SEL2 <= "11"; -- IMMEDIATE path
            PC_INC <= '1';
            current_state <= S_FETCH_SETUP;

          when S_HALT =>
            -- remain halted; DONE already asserted
            null;
            

          when others =>
            null;
        end case;
      end if;
    end process;




end behavioral;



