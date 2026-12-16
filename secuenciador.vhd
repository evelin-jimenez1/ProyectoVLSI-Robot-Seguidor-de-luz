-- secuenciador: activa un sensor a la vez, en turnos, para que los ultrasonicos
-- no se interfieran. Cada canal dispara una vez por periodo.
library ieee;
use ieee.std_logic_1164.all;

entity secuenciador is
    generic (
        CANALES : positive := 4;
        PERIODO : positive := 60 -- 60 ticks de 1 ms = 60 ms por canal
    );
    port (
        clk    : in  std_logic;
        rst    : in  std_logic;
        tick   : in  std_logic;
        en_out : out std_logic_vector(CANALES - 1 downto 0)
    );
end entity secuenciador;

architecture rtl of secuenciador is
    signal cnt   : integer range 0 to PERIODO - 1 := 0;
    signal canal : integer range 0 to CANALES - 1 := 0;
begin
    process(clk)
        variable pulso : std_logic_vector(CANALES - 1 downto 0);
    begin
        if rising_edge(clk) then
            pulso := (others => '0');
            if rst = '1' then
                cnt   <= 0;
                canal <= 0;
            elsif tick = '1' then
                if cnt = PERIODO - 1 then
                    cnt          <= 0;
                    pulso(canal) := '1';
                    if canal = CANALES - 1 then
                        canal <= 0;
                    else
                        canal <= canal + 1;
                    end if;
                else
                    cnt <= cnt + 1;
                end if;
            end if;
            en_out <= pulso;
        end if;
    end process;
end architecture rtl;
