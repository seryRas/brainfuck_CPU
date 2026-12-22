-- cpu.vhd: Simple 8-bit CPU (BrainFuck interpreter)
-- Copyright (C) 2025 Brno University of Technology,
--                    Faculty of Information Technology
-- Author(s): Rastislav Šerý <xseryra00 AT stud.fit.vutbr.cz>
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

  signal SCAN_PC : std_logic_vector(12 downto 0) := (others => '0');
  signal SCAN_INC : std_logic;
  constant RDATA1 : std_logic_vector(7 downto 0) := "00000001";


  --MX1 signal
  signal SEL : std_logic;
  signal ADDR_SCAN_MODE : std_logic;

  --MX2 signal
  signal SEL2 : std_logic_vector(1 downto 0);
  signal HEX_WR : std_logic_vector(7 downto 0);
  signal DATA_REG : std_logic_vector(7 downto 0) := (others => '0');

  --CNT signals
  signal CNT_INC, CNT_DEC, CNT_RESET : std_logic;
  signal CNT_OUT : std_logic_vector(13 downto 0);
  constant COUT1 : std_logic_vector(13 downto 0) := "00000000000001";


  --FSM
  type cpu_state is (
    S_RESET,
    S_FIND_SETUP, S_FIND_SAMPLE, S_FIND_WAIT,
    S_FETCH_SETUP, S_FETCH_SAMPLE, S_DECODE, S_FETCH_WAIT,
    S_DATA_INC_R, S_DATA_INC_SAMPLE, S_DATA_INC_W,S_DATA_INC_WAIT,
    S_DATA_DEC_R, S_DATA_DEC_SAMPLE, S_DATA_DEC_W, S_DATA_DEC_WAIT,
    S_PRINT_START, S_PRINT_WRITE, S_PRINT_WAIT,
    S_INPUT_START, S_INPUT_READ,
    S_WHILE_COMPARE, S_WHILE_GET, S_WHILE_SKIP, S_WHILE_SKIP_SETUP, S_WHILE_WAIT,
    S_WHILE_RETURN_COMPARE, S_WHILE_RETURN_GET, S_WHILE_RETURN, S_WHILE_RETURN_SETUP, S_WHILE_RETURN_WAIT,
    S_DO_WHILE_BEGIN,
    S_DO_WHILE_GET, S_DO_WHILE_COMPARE, S_DO_WHILE_RETURN_SETUP, S_DO_WHILE_RETURN, S_DO_WHILE_WAIT,
    S_HEX_WRITE,
    S_HALT
  );


  signal OP_CODE : std_logic_vector(7 downto 0);
  constant OP_RET : std_logic_vector(7 downto 0) := x"40";
  constant OP_INC_PTR : std_logic_vector(7 downto 0) := x"3E";
  constant OP_DEC_PTR : std_logic_vector(7 downto 0) := x"3C";
  constant OP_INC_DATA : std_logic_vector(7 downto 0) := x"2B";
  constant OP_DEC_DATA : std_logic_vector(7 downto 0) := x"2D";
  constant OP_WHILE_START : std_logic_vector(7 downto 0) := x"5B";
  constant OP_WHILE_END : std_logic_vector(7 downto 0) := x"5D";
  constant OP_DO_WHILE_START : std_logic_vector(7 downto 0) := x"28";
  constant OP_DO_WHILE_END : std_logic_vector(7 downto 0) := x"29";
  constant OP_PUTCHAR : std_logic_vector(7 downto 0) := x"2E";
  constant OP_GETCHAR : std_logic_vector(7 downto 0) := x"2C";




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
    
  --MX1
  ADDRESS_SELECT : process(SCAN_PC, PC, PTR, ADDR_SCAN_MODE, SEL)
  begin
    if ADDR_SCAN_MODE = '1' then
      DATA_ADDR <= SCAN_PC;
    elsif SEL = '1' then
      DATA_ADDR <= PTR;
    else
      DATA_ADDR <= PC;
    end if;
  end process;

  --MX2
    with SEL2 select
      DATA_WDATA <= IN_DATA               when "00",
                    DATA_REG + RDATA1     when "01",
                    DATA_REG - RDATA1     when "10",
                    HEX_WR             when others;

  --CNT
    PROCESS_COUT : process(CLK, RESET)
    begin
      if RESET = '1' then
        CNT_OUT <= (others => '0');
      elsif rising_edge(CLK) then
        if CNT_RESET = '1' then
          CNT_OUT <= (others => '0');
        elsif CNT_INC = '1' then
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
            PTR <= PTR_LOAD_VAL;
          elsif PTR_INC = '1' then
            if PTR = "1111111111111" then
              PTR <= (others => '0');
            else
              PTR <= PTR + 1;
            end if;
          elsif PTR_DEC = '1' then
            if PTR = "0000000000000" then
              PTR <= "1111111111111";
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
        PC_INC <= '0'; PC_DEC <= '0'; SCAN_INC <= '0';
        PTR_INC <= '0'; PTR_DEC <= '0'; PTR_LOAD <= '0';
        CNT_INC <= '0'; CNT_DEC <= '0'; CNT_RESET <= '0';
        OUT_WE <= '0'; IN_REQ <= '0';
        DATA_EN <= '0'; OUT_DATA <= (others => '0');
        SEL2 <= "00";

        case current_state is
          when S_RESET =>
            if EN = '1' then
              current_state <= S_FIND_SETUP;
            end if;
          when S_FIND_SETUP =>
            ADDR_SCAN_MODE <= '1';
            DATA_RDWR <= '1';
            DATA_EN   <= '1';
            current_state <= S_FIND_WAIT;

          when S_FIND_WAIT =>
              current_state <= S_FIND_SAMPLE;

          when S_FIND_SAMPLE =>
            ADDR_SCAN_MODE <= '1';
            DATA_EN <= '1';
            DATA_RDWR <= '1';
            if DATA_RDATA = OP_RET then
              READY <= '1';
              PTR_LOAD <= '1';
              PTR_LOAD_VAL <= SCAN_PC + 1;
              ADDR_SCAN_MODE <= '0';
              current_state <= S_FETCH_SETUP;
            else
              SCAN_INC <= '1';
              current_state <= S_FIND_SETUP;
            end if;
          when S_FETCH_SETUP =>
            SEL <= '0';
            DATA_EN <= '1';
            DATA_RDWR <= '1';  
            current_state <= S_FETCH_WAIT;

          when S_FETCH_WAIT =>
            SEL <= '0';
            DATA_EN <= '1';
            DATA_RDWR <= '1';  
            current_state <= S_FETCH_SAMPLE;

          when S_FETCH_SAMPLE =>
            SEL <= '0';
            DATA_EN <= '1';
            DATA_RDWR <= '1';
            OP_CODE <= DATA_RDATA;
            current_state <= S_DECODE;
            
          when S_DECODE =>
            case OP_CODE is
              when OP_INC_PTR =>
                PTR_INC <= '1';
                PC_INC <= '1';
                current_state <= S_FETCH_SETUP;
              
              when OP_DEC_PTR =>
                PTR_DEC <= '1';
                PC_INC <= '1';
                current_state <= S_FETCH_SETUP;

              when OP_INC_DATA =>
                current_state <= S_DATA_INC_R;
              
              when OP_DEC_DATA =>
                current_state <= S_DATA_INC_R;

              when OP_PUTCHAR =>
                current_state <= S_PRINT_START;

              when OP_GETCHAR =>
                current_state <= S_INPUT_START;

              when OP_WHILE_START =>
                current_state <= S_WHILE_GET;

              when OP_WHILE_END =>
                current_state <= S_WHILE_RETURN_GET;

              when OP_DO_WHILE_START =>
                current_state <= S_DO_WHILE_BEGIN;
              
              when OP_DO_WHILE_END =>
                current_state <= S_DO_WHILE_GET;

              when x"30" => HEX_WR <= x"00"; current_state <= S_HEX_WRITE; -- '0'
              when x"31" => HEX_WR <= x"10"; current_state <= S_HEX_WRITE; -- '1'
              when x"32" => HEX_WR <= x"20"; current_state <= S_HEX_WRITE; -- '2'
              when x"33" => HEX_WR <= x"30"; current_state <= S_HEX_WRITE; -- '3'
              when x"34" => HEX_WR <= x"40"; current_state <= S_HEX_WRITE; -- '4'
              when x"35" => HEX_WR <= x"50"; current_state <= S_HEX_WRITE; -- '5'
              when x"36" => HEX_WR <= x"60"; current_state <= S_HEX_WRITE; -- '6'
              when x"37" => HEX_WR <= x"70"; current_state <= S_HEX_WRITE; -- '7'
              when x"38" => HEX_WR <= x"80"; current_state <= S_HEX_WRITE; -- '8'
              when x"39" => HEX_WR <= x"90"; current_state <= S_HEX_WRITE; -- '9'

              when x"41" => HEX_WR <= x"A0"; current_state <= S_HEX_WRITE; -- 'A'
              when x"42" => HEX_WR <= x"B0"; current_state <= S_HEX_WRITE; -- 'B'
              when x"43" => HEX_WR <= x"C0"; current_state <= S_HEX_WRITE; -- 'C'
              when x"44" => HEX_WR <= x"D0"; current_state <= S_HEX_WRITE; -- 'D'
              when x"45" => HEX_WR <= x"E0"; current_state <= S_HEX_WRITE; -- 'E'
              when x"46" => HEX_WR <= x"F0"; current_state <= S_HEX_WRITE; -- 'F'

              when OP_RET =>
                DONE <= '1';
                current_state <= S_HALT;
              
              when others => 
                PC_INC <= '1';
                current_state <= S_FETCH_SETUP;
            end case;
          
          when S_DATA_INC_R =>
            SEL <= '1';
            DATA_EN <= '1';
            DATA_RDWR <= '1';
            current_state <= S_DATA_INC_WAIT;

          when S_DATA_INC_WAIT =>
            SEL <= '1';
            DATA_EN <= '1';
            DATA_RDWR <= '1';
            current_state <= S_DATA_INC_SAMPLE;

          
          when S_DATA_INC_SAMPLE =>
            SEL <= '1';
            DATA_EN <= '1';
            DATA_RDWR <= '1';
            DATA_REG <= DATA_RDATA;
            current_state <= S_DATA_INC_W;
          
          when S_DATA_INC_W =>
            SEL <= '1';
            DATA_EN <= '1';
            DATA_RDWR <= '0';
            if OP_CODE = OP_INC_DATA then
              SEL2 <= "01";
            else
              SEL2 <= "10";
            end if;
            PC_INC <= '1';
            current_state <= S_FETCH_SETUP;

          when S_DATA_DEC_R =>
            SEL <= '1';
            DATA_EN <= '1';
            DATA_RDWR <= '1';
            current_state <= S_DATA_DEC_WAIT;

          when S_DATA_DEC_WAIT =>
            SEL <= '1';
            DATA_EN <= '1';
            DATA_RDWR <= '1';
            current_state <= S_DATA_DEC_SAMPLE;
          
          when S_DATA_DEC_SAMPLE =>
            SEL <= '1';
            DATA_REG <= DATA_RDATA;
            current_state <= S_DATA_DEC_W;
          
          when S_DATA_DEC_W =>
            SEL <= '1';
            DATA_EN <= '1';
            DATA_RDWR <= '0';
            SEL2 <= "10";
            PC_INC <= '1';
            current_state <= S_FETCH_SETUP;

          when S_PRINT_START =>
            SEL <= '1';
            DATA_EN <= '1';
            DATA_RDWR <= '1';
            current_state <= S_PRINT_WAIT;
          
          when S_PRINT_WAIT =>
            SEL <= '1';
            DATA_EN <= '1';
            DATA_RDWR <= '1';
            if OUT_BUSY = '0' then
              current_state <= S_PRINT_WRITE;
            else
              current_state <= S_PRINT_WAIT;
            end if;
          

          when S_PRINT_WRITE =>
            SEL <= '1';
            DATA_EN <= '1';
            OUT_DATA <= DATA_RDATA;
            OUT_WE <= '1';
            PC_INC <= '1';
            current_state <= S_FETCH_SETUP; 

          when S_INPUT_START =>
            IN_REQ <= '1';
            if IN_VLD = '1' then
              current_state <= S_INPUT_READ;
            else
              current_state <= S_INPUT_START;
            end if;

          when S_INPUT_READ =>
            SEL <= '1';
            DATA_EN <= '1';
            DATA_RDWR <= '0';
            SEL2 <= "00";
            PC_INC <= '1';
            current_state <= S_FETCH_SETUP;

          when S_HEX_WRITE =>
            SEL <= '1';
            DATA_EN <= '1';
            DATA_RDWR <= '0';
            SEL2 <= "11";
            PC_INC <= '1';
            current_state <= S_FETCH_SETUP;

          when S_WHILE_GET =>
            SEL <= '1';
            DATA_EN <= '1';
            DATA_RDWR <= '1';
            current_state <= S_WHILE_WAIT;

          when S_WHILE_WAIT =>
            SEL <= '1';
            DATA_EN <= '1';
            DATA_RDWR <= '1';
            current_state <= S_WHILE_COMPARE;
          
          when S_WHILE_COMPARE =>
            SEL <= '1';
            DATA_EN <= '1';
            DATA_RDWR <= '1';
            if DATA_RDATA = "00000000" then
              CNT_INC <= '1';
              PC_INC <= '1';
              current_state <= S_WHILE_SKIP_SETUP;
            else
              PC_INC <= '1';
              CNT_RESET <= '1';
              current_state <= S_FETCH_SETUP;
            end if;

          when S_WHILE_SKIP_SETUP =>
            SEL <= '0';
            DATA_EN <= '1';
            DATA_RDWR <= '1';
            current_state <= S_WHILE_SKIP;

          when S_WHILE_SKIP =>
            SEL <= '0';
            DATA_EN <= '1';
            DATA_RDWR <= '1';
            if DATA_RDATA = OP_WHILE_START then
              PC_INC <= '1';
              CNT_INC <= '1';
              current_state <= S_WHILE_SKIP_SETUP;
            elsif DATA_RDATA = OP_WHILE_END then
              CNT_DEC <= '1';
              if CNT_OUT = "00000000000001" then
                PC_INC <= '1';
                current_state <= S_FETCH_SETUP;
              else
                PC_INC <= '1';
                current_state <= S_WHILE_SKIP_SETUP;
              end if;
            else
              PC_INC <= '1';
              current_state <= S_WHILE_SKIP_SETUP;
            end if;

          when S_WHILE_RETURN_GET =>
            SEL <= '1';
            DATA_EN <= '1';
            DATA_RDWR <= '1';
            current_state <= S_WHILE_RETURN_WAIT;
            
          when S_WHILE_RETURN_WAIT =>
            SEL <= '1';
            DATA_EN <= '1';
            DATA_RDWR <= '1';
            current_state <= S_WHILE_RETURN_COMPARE;

          when S_WHILE_RETURN_COMPARE =>
            SEL <= '1';
            DATA_EN <= '1';
            DATA_RDWR <= '1';
            if DATA_RDATA = "00000000" then
              PC_INC <= '1';
              current_state <= S_FETCH_SETUP;
            else
              CNT_INC <= '1';
              PC_DEC <= '1';
              current_state <= S_WHILE_RETURN_SETUP;
            end if;

            
          when S_WHILE_RETURN_SETUP =>
            SEL <= '0';
            DATA_EN <= '1';
            DATA_RDWR <= '1';
            current_state <= S_WHILE_RETURN;

          when S_WHILE_RETURN =>
            SEL <= '0';
            DATA_EN <= '1';
            DATA_RDWR <= '1';
            if DATA_RDATA = OP_WHILE_END then
              PC_DEC <= '1';
              CNT_INC <= '1';
              current_state <= S_WHILE_RETURN_SETUP;
            elsif DATA_RDATA = OP_WHILE_START then
              CNT_DEC <= '1';
              if CNT_OUT = "00000000000001" then
                PC_INC <= '1';
                CNT_RESET <= '1';
                current_state <= S_FETCH_SETUP;
              else
                PC_DEC <= '1';
                current_state <= S_WHILE_RETURN_SETUP;
              end if;
            else
              PC_DEC <= '1';
              current_state <= S_WHILE_RETURN_SETUP;
            end if;

          
          when S_DO_WHILE_BEGIN =>
            PC_INC <= '1';
            current_state <= S_FETCH_SETUP;
          
          when S_DO_WHILE_GET =>
            SEL <= '1';
            DATA_EN <= '1';
            DATA_RDWR <= '1';
            current_state <= S_DO_WHILE_WAIT;

          when S_DO_WHILE_WAIT =>
            SEL <= '1';
            DATA_EN <= '1';
            DATA_RDWR <= '1';
            current_state <= S_DO_WHILE_COMPARE;

          when S_DO_WHILE_COMPARE =>
            SEL <= '1';
            DATA_EN <= '1';
            DATA_RDWR <= '1';
            if DATA_RDATA = "00000000" then
              PC_INC <= '1';
              current_state <= S_FETCH_SETUP;
            else
              CNT_INC <= '1';
              PC_DEC <= '1';
              current_state <= S_DO_WHILE_RETURN_SETUP;
            end if;

          when S_DO_WHILE_RETURN_SETUP =>
            SEL <= '0';
            DATA_EN <= '1';
            DATA_RDWR <= '1';
            current_state <= S_DO_WHILE_RETURN;
            
          when S_DO_WHILE_RETURN =>
            SEL <= '0';
            DATA_EN <= '1';
            DATA_RDWR <= '1';
            if DATA_RDATA = OP_DO_WHILE_END then
              PC_DEC <= '1';
              CNT_INC <= '1';
              current_state <= S_DO_WHILE_RETURN_SETUP;
            elsif DATA_RDATA = OP_DO_WHILE_START then
              CNT_DEC <= '1';
              if CNT_OUT = "00000000000001" then
                PC_INC <= '1';
                CNT_RESET <= '1';
                current_state <= S_FETCH_SETUP;
              else
                PC_DEC <= '1';
                current_state <= S_DO_WHILE_RETURN_SETUP;
              end if;
            else
              PC_DEC <= '1';
              current_state <= S_DO_WHILE_RETURN_SETUP;
            end if;

          when S_HALT =>
            null;

          when others =>
            null;
        end case;
      end if;
    end process;




end behavioral;



