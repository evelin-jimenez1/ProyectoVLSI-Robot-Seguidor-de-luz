-- ============================================================================
-- fsm_navegacion.vhd  |  HISTORIAL DE CAMBIOS
-- [v1] 2026-12-03: SEGUIR: en las curvas la rueda interna sube de 40% a 60% para que las dos ruedas empujen.
-- [v2] 2026-12-03: BUSCAR: duty de 60% a 80% porque con 60% los motores no arrancaban.
-- [v3] 2026-12-03: Impulso de arranque: 200 ms al 100% tras reset y cada cambio de estado, para vencer la friccion estatica.
-- [v4] 2026-12-04: SEGUIR/BUSCAR: con luz lateral gira en su sitio hasta que el sensor frontal la ve; memoria del ultimo lado con luz.
-- [v5] 2026-12-04: Giros de busqueda mas lentos (constante DUTY_GIRO_LUZ), META exige 0.5 s sostenidos (T_META_MS) e impulso de arranque solo tras reset/ESQUIVA/GIRO.
-- [v6] 2026-12-04: DUTY_GIRO_LUZ de 153 a 180 (70%): punto medio entre potencia y velocidad de giro.
-- ============================================================================
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity fsm_navegacion is
    port (
        clk      : in  std_logic;
        rst      : in  std_logic;
        tick_ms  : in  std_logic;
        luz      : in  std_logic_vector(3 downto 0); -- 0:F, 1:I, 2:D, 3:A
        obs      : in  std_logic_vector(3 downto 0); -- 0:F, 1:I, 2:D, 3:A
        cerca_f  : in  std_logic;
        atasco   : in  std_logic;
        estado   : out std_logic_vector(3 downto 0); -- 1..5 directo a display_telemetria
        wd_en    : out std_logic;
        wd_clr   : out std_logic;
        dir_izq  : out std_logic;
        dir_der  : out std_logic;
        duty_izq : out std_logic_vector(7 downto 0);
        duty_der : out std_logic_vector(7 downto 0)
    );
end entity fsm_navegacion;

architecture rtl of fsm_navegacion is
    constant ST_BUSCAR  : std_logic_vector(3 downto 0) := "0001"; -- 1
    constant ST_SEGUIR  : std_logic_vector(3 downto 0) := "0010"; -- 2
    constant ST_ESQUIVA : std_logic_vector(3 downto 0) := "0011"; -- 3
    constant ST_GIRO    : std_logic_vector(3 downto 0) := "0100"; -- 4
    constant ST_META    : std_logic_vector(3 downto 0) := "0101"; -- 5

    -- [v5] Ajustes faciles de calibrar
    constant DUTY_GIRO_LUZ : natural := 180; -- [v6] 153 -> 180 (70%): punto medio, con 153 no giraba por el peso
    -- giro buscando/siguiendo luz (0..255). Mas bajo = mas lento
    constant T_META_MS     : natural := 500; -- ms que deben mantenerse luz frontal + obstaculo cerca para entrar a META

    signal est_act : std_logic_vector(3 downto 0) := ST_BUSCAR;
    signal ms_giro : integer range 0 to 1400 := 0;
    -- [v3] Impulso de arranque: 200 ms a duty maximo tras cada cambio de estado
    signal est_prev : std_logic_vector(3 downto 0) := "0000";
    signal ms_kick  : integer range 0 to 255 := 0;
    signal kick     : std_logic := '1';
    -- [v5] Impulso solo despues de reset (200 ms)
    signal ms_ini   : integer range 0 to 255 := 0;
    signal ini      : std_logic := '1';
    -- [v5] Tiempo que lleva cumpliendose la condicion de META
    signal ms_meta  : integer range 0 to 1000 := 0;
    -- [v4] Ultimo lado donde se vio luz: '1' = derecha, '0' = izquierda
    signal ultimo_lado : std_logic := '1';
begin
    -- [v3] Proceso que mide 200 ms desde el ultimo cambio de estado (o reset)
    process(clk)
    begin
        if rising_edge(clk) then
            if rst = '1' then
                est_prev <= "0000";
                ms_kick  <= 0;
                ms_ini   <= 0;
            else
                if (tick_ms = '1') and (ms_ini < 200) then
                    ms_ini <= ms_ini + 1;
                end if;
                est_prev <= est_act;
                if est_act /= est_prev then
                    ms_kick <= 0;
                elsif (tick_ms = '1') and (ms_kick < 200) then
                    ms_kick <= ms_kick + 1;
                end if;
            end if;
        end if;
    end process;

    kick <= '1' when ms_kick < 200 else '0';
    ini  <= '1' when ms_ini < 200 else '0';

    process(clk)
        variable hay_luz    : boolean;
        variable hay_obs    : boolean;
        variable es_esquina : boolean;
    begin
        if rising_edge(clk) then
            if rst = '1' then
                est_act <= ST_BUSCAR;
                ms_giro <= 0;
                ms_meta <= 0;
                ultimo_lado <= '1';
            else
                -- [v5] La condicion de META debe sostenerse T_META_MS antes de actuar
                if (luz(0) = '1') and (cerca_f = '1') then
                    if (tick_ms = '1') and (ms_meta < T_META_MS) then
                        ms_meta <= ms_meta + 1;
                    end if;
                else
                    ms_meta <= 0;
                end if;
                -- [v4] Recuerda el ultimo lado donde vio luz (para orientar la busqueda)
                if luz(2) = '1' then
                    ultimo_lado <= '1';
                elsif luz(1) = '1' then
                    ultimo_lado <= '0';
                end if;
                hay_luz    := (luz /= "0000");
                -- Si el sensor frontal ve el foco (luz(0)='1'), no esquiva el propio foco al acercarse
                hay_obs    := ((obs(0) = '1') and (luz(0) = '0')) or (obs(1) = '1') or (obs(2) = '1');
                es_esquina := (obs(0) = '1') and (luz(0) = '0') and ((obs(1) = '1') or (obs(2) = '1'));

                case est_act is
                    when ST_META =>
                        est_act <= ST_META;

                    when ST_GIRO =>
                        if tick_ms = '1' then
                            if (ms_giro < 800) and (obs(3) = '1') then
                                ms_giro <= 800;
                            elsif ms_giro >= 1400 then
                                ms_giro <= 0;
                                est_act <= ST_BUSCAR;
                            else
                                ms_giro <= ms_giro + 1;
                            end if;
                        end if;

                    when others =>
                        ms_giro <= 0;
                        -- [v5] META solo si la condicion se mantiene T_META_MS (evita falsos positivos)
                        if (luz(0) = '1') and (cerca_f = '1') and (ms_meta >= T_META_MS) then
                            est_act <= ST_META;
                        elsif (atasco = '1') or es_esquina then
                            est_act <= ST_GIRO;
                        elsif hay_obs then
                            est_act <= ST_ESQUIVA;
                        elsif hay_luz then
                            est_act <= ST_SEGUIR;
                        else
                            est_act <= ST_BUSCAR;
                        end if;
                end case;
            end if;
        end if;
    end process;

    wd_en  <= '1' when (est_act = ST_ESQUIVA) else '0';
    wd_clr <= '1' when (est_act /= ST_ESQUIVA) else '0';

    process(est_act, luz, obs, ms_giro, kick, ini, ultimo_lado)
    begin
        dir_izq  <= '1';
        dir_der  <= '1';
        duty_izq <= std_logic_vector(to_unsigned(0, 8));
        duty_der <= std_logic_vector(to_unsigned(0, 8));

        case est_act is
            when ST_BUSCAR =>
                -- [v4] BUSCAR: gira sobre su eje hacia el ultimo lado donde vio luz
                if ultimo_lado = '1' then
                    dir_izq <= '1'; dir_der <= '0'; -- derecha (horario)
                else
                    dir_izq <= '0'; dir_der <= '1'; -- izquierda
                end if;
                duty_izq <= std_logic_vector(to_unsigned(DUTY_GIRO_LUZ, 8)); -- [v5] giro mas lento
                duty_der <= std_logic_vector(to_unsigned(DUTY_GIRO_LUZ, 8));

            when ST_SEGUIR =>
                -- [v4] SEGUIR: con luz lateral gira EN SU SITIO hasta que el sensor frontal la vea (antes hacia curva avanzando)
                if luz(0) = '1' then -- Luz al frente: avanza recto
                    dir_izq  <= '1'; dir_der  <= '1';
                    duty_izq <= std_logic_vector(to_unsigned(204, 8)); -- 80%
                    duty_der <= std_logic_vector(to_unsigned(204, 8));
                elsif luz(1) = '1' then -- Luz a la izquierda: gira en su sitio a la izquierda
                    dir_izq  <= '0'; dir_der  <= '1';
                    duty_izq <= std_logic_vector(to_unsigned(DUTY_GIRO_LUZ, 8));
                    duty_der <= std_logic_vector(to_unsigned(DUTY_GIRO_LUZ, 8));
                elsif luz(2) = '1' then -- Luz a la derecha: gira en su sitio a la derecha
                    dir_izq  <= '1'; dir_der  <= '0';
                    duty_izq <= std_logic_vector(to_unsigned(DUTY_GIRO_LUZ, 8));
                    duty_der <= std_logic_vector(to_unsigned(DUTY_GIRO_LUZ, 8));
                else -- Luz solo atras: gira hacia el ultimo lado visto
                    if ultimo_lado = '1' then
                        dir_izq <= '1'; dir_der <= '0';
                    else
                        dir_izq <= '0'; dir_der <= '1';
                    end if;
                    duty_izq <= std_logic_vector(to_unsigned(DUTY_GIRO_LUZ, 8));
                    duty_der <= std_logic_vector(to_unsigned(DUTY_GIRO_LUZ, 8));
                end if;

            when ST_ESQUIVA =>
                if obs(1) = '1' then
                    dir_izq <= '1'; dir_der <= '0';
                else
                    dir_izq <= '0'; dir_der <= '1';
                end if;
                duty_izq <= std_logic_vector(to_unsigned(179, 8)); -- 70%
                duty_der <= std_logic_vector(to_unsigned(179, 8));

            when ST_GIRO =>
                if ms_giro < 800 then
                    dir_izq <= '0'; dir_der <= '0';
                else
                    dir_izq <= '0'; dir_der <= '1';
                end if;
                duty_izq <= std_logic_vector(to_unsigned(230, 8)); -- 90%
                duty_der <= std_logic_vector(to_unsigned(230, 8));

            when others => -- ST_META
                duty_izq <= std_logic_vector(to_unsigned(0, 8));
                duty_der <= std_logic_vector(to_unsigned(0, 8));
        end case;

        -- [v5] Impulso de arranque solo tras reset y en ESQUIVA/GIRO; no se aplica a los giros de busqueda ni a META
        if (est_act /= ST_META) and
           ((ini = '1') or ((kick = '1') and ((est_act = ST_ESQUIVA) or (est_act = ST_GIRO)))) then
            duty_izq <= std_logic_vector(to_unsigned(255, 8));
            duty_der <= std_logic_vector(to_unsigned(255, 8));
        end if;
    end process;

    estado <= est_act;
end architecture rtl;