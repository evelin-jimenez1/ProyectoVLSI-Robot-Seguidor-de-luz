-- ============================================================================
-- ultra_diag.vhd | 2 ultrasonicos HC-SR04 DIAGONALES (entre el frontal y los laterales)
--   echo_d(0) / trig_d(0) / obs_d(0) = diagonal IZQUIERDA
--   echo_d(1) / trig_d(1) / obs_d(1) = diagonal DERECHA
-- Bloque autocontenido: trae su propio secuenciador, el sincronizador de 2 FF del echo y dos 'ultrasonico'.
-- No toca el secuenciador ni los 4 ultrasonicos que ya existen: dispara DESFASE_MS dentro de cada periodo de 60 ms,
-- cuando los 4 originales no estan midiendo (ellos disparan en el ms 59 y terminan antes del ms 38 de su ranura),
-- asi nunca hay dos sensores disparando a la vez (sin interferencia) y los 4 originales siguen igual.
-- Los 2 diagonales se alternan: cada uno se actualiza cada 2*PERIODO_MS = 120 ms.
-- ============================================================================
library ieee;
use ieee.std_logic_1164.all;

entity ultra_diag is
    generic (
        UMBRAL_US  : positive := 580;   -- 580 us (~10 cm), igual que los otros 4
        TIMEOUT_US : positive := 3000;  -- 3 ms (~50 cm): solo interesa lo cercano, la medicion termina rapido
        PERIODO_MS : positive := 60;    -- debe ser igual al PERIODO del secuenciador original
        DESFASE_MS : natural  := 45     -- ms del periodo en que dispara (debe ser < PERIODO_MS)
    );
    port (
        clk         : in  std_logic;
        rst         : in  std_logic;
        tick_us     : in  std_logic;                     -- el mismo tick de 1 us de los otros ultrasonicos
        tick_ms     : in  std_logic;                     -- el mismo tick de 1 ms del secuenciador
        echo_d      : in  std_logic_vector(1 downto 0);  -- echo crudo (ya con divisor a 3.3 V)
        trig_d      : out std_logic_vector(1 downto 0);
        obs_d       : out std_logic_vector(1 downto 0);  -- '1' = obstaculo cercano
        alerta_diag : out std_logic                      -- obs_d(0) or obs_d(1) (para un LED de depuracion)
    );
end entity ultra_diag;

architecture rtl of ultra_diag is
    signal cnt     : integer range 0 to PERIODO_MS - 1 := 0;
    signal canal   : std_logic := '0';
    signal start_d : std_logic_vector(1 downto 0) := "00";
    signal echo_s  : std_logic_vector(1 downto 0);
    signal obs_r   : std_logic_vector(1 downto 0);
begin
    assert DESFASE_MS < PERIODO_MS report "DESFASE_MS debe ser menor que PERIODO_MS" severity failure;

    -- Secuenciador propio: un disparo por periodo, alternando izquierda / derecha
    process(clk)
    begin
        if rising_edge(clk) then
            start_d <= "00";
            if rst = '1' then
                cnt   <= 0;
                canal <= '0';
            elsif tick_ms = '1' then
                if cnt = DESFASE_MS then
                    if canal = '0' then
                        start_d(0) <= '1';
                    else
                        start_d(1) <= '1';
                    end if;
                end if;
                if cnt = PERIODO_MS - 1 then
                    cnt   <= 0;
                    canal <= not canal;
                else
                    cnt <= cnt + 1;
                end if;
            end if;
        end if;
    end process;

    -- Sincronizador de 2 FF para los echo (mismo bloque que el resto del proyecto)
    u_sync : entity work.verificador
        generic map (ANCHO => 2, INVERTIR => false)
        port map (clk => clk, rst => rst, d_in => echo_d, d_out => echo_s);

    u_izq : entity work.ultrasonico
        generic map (UMBRAL_US => UMBRAL_US, TIMEOUT_US => TIMEOUT_US)
        port map (clk => clk, rst => rst, tick_us => tick_us, start => start_d(0),
                  echo => echo_s(0), trig => trig_d(0), alerta => obs_r(0), dist_us => open);

    u_der : entity work.ultrasonico
        generic map (UMBRAL_US => UMBRAL_US, TIMEOUT_US => TIMEOUT_US)
        port map (clk => clk, rst => rst, tick_us => tick_us, start => start_d(1),
                  echo => echo_s(1), trig => trig_d(1), alerta => obs_r(1), dist_us => open);

    obs_d       <= obs_r;
    alerta_diag <= obs_r(0) or obs_r(1);
end architecture rtl;
