-- display_telemetria: convierte un numero de 4 bits al codigo de 7 segmentos (0 a F).
-- En el robot muestra el estado actual: 1 BUSCAR, 2 SEGUIR, 3 ESQUIVA, 4 GIRO, 5 META.
library ieee;
use ieee.std_logic_1164.all;

entity display_telemetria is
    generic (
        ACTIVO_BAJO : boolean := true -- true para Terasic DE10-Lite
    );
    port (
        bin_in  : in  std_logic_vector(3 downto 0);
        seg_out : out std_logic_vector(6 downto 0) -- g f e d c b a
    );
end entity display_telemetria;

architecture rtl of display_telemetria is
    signal seg_alto : std_logic_vector(6 downto 0);
begin
    with bin_in select
        seg_alto <= "0111111" when "0000",
                    "0000110" when "0001",
                    "1011011" when "0010",
                    "1001111" when "0011",
                    "1100110" when "0100",
                    "1101101" when "0101",
                    "1111101" when "0110",
                    "0000111" when "0111",
                    "1111111" when "1000",
                    "1101111" when "1001",
                    "1110111" when "1010",
                    "1111100" when "1011",
                    "0111001" when "1100",
                    "1011110" when "1101",
                    "1111001" when "1110",
                    "1110001" when "1111",
                    "0000000" when others;

    seg_out <= not seg_alto when ACTIVO_BAJO else seg_alto;
end architecture rtl;
