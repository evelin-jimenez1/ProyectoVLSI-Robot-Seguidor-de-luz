-- ============================================================================
-- fsm_navegacion.vhd  |  HISTORIAL DE CAMBIOS
-- [v1] 2026-12-03: SEGUIR: en las curvas la rueda interna sube de 40% a 60% para que las dos ruedas empujen.
-- [v2] 2026-12-03: BUSCAR: duty de 60% a 80% porque con 60% los motores no arrancaban.
-- [v3] 2026-12-03: Impulso de arranque: 200 ms al 100% tras reset y cada cambio de estado, para vencer la friccion estatica.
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

    signal est_act : std_logic_vector(3 downto 0) := ST_BUSCAR;
    signal ms_giro : integer range 0 to 1400 := 0;
    -- [v3] Impulso de arranque: 200 ms a duty maximo tras cada cambio de estado
    signal est_prev : std_logic_vector(3 downto 0) := "0000";
    signal ms_kick  : integer range 0 to 255 := 0;
    signal kick     : std_logic := '1';
begin
    -- [v3] Proceso que mide 200 ms desde el ultimo cambio de estado (o reset)
    process(clk)
    begin
        if rising_edge(clk) then
            if rst = '1' then
                est_prev <= "0000";
                ms_kick  <= 0;
            else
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

    process(clk)
        variable hay_luz    : boolean;
        variable hay_obs    : boolean;
        variable es_esquina : boolean;
    begin
        if rising_edge(clk) then
            if rst = '1' then
                est_act <= ST_BUSCAR;
                ms_giro <= 0;
            else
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
                        if (luz(0) = '1') and (cerca_f = '1') then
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

    process(est_act, luz, obs, ms_giro, kick)
    begin
        dir_izq  <= '1';
        dir_der  <= '1';
        duty_izq <= std_logic_vector(to_unsigned(0, 8));
        duty_der <= std_logic_vector(to_unsigned(0, 8));

        case est_act is
            when ST_BUSCAR =>
                dir_izq  <= '1'; dir_der  <= '0';
                -- [v2] BUSCAR: 60% -> 80% (153 -> 204); con 60% los motores no arrancaban
                duty_izq <= std_logic_vector(to_unsigned(204, 8)); -- 80%
                duty_der <= std_logic_vector(to_unsigned(204, 8)); -- 80%

            when ST_SEGUIR =>
                if luz(0) = '1' then -- Frente
                    dir_izq  <= '1'; dir_der  <= '1';
                    duty_izq <= std_logic_vector(to_unsigned(204, 8)); -- 80%
                    duty_der <= std_logic_vector(to_unsigned(204, 8));
                elsif luz(1) = '1' then -- Izquierda
                    dir_izq  <= '1'; dir_der  <= '1';
                    -- [v1] Rueda interna de la curva: 40% -> 60% (102 -> 153) para que ambas ruedas empujen
                    duty_izq <= std_logic_vector(to_unsigned(153, 8)); -- 60% (rueda interna tambien empuja)
                    duty_der <= std_logic_vector(to_unsigned(204, 8)); -- 80%
                elsif luz(2) = '1' then -- Derecha
                    dir_izq  <= '1'; dir_der  <= '1';
                    duty_izq <= std_logic_vector(to_unsigned(204, 8)); -- 80%
                    -- [v1] Rueda interna de la curva: 40% -> 60% (102 -> 153) para que ambas ruedas empujen
                    duty_der <= std_logic_vector(to_unsigned(153, 8)); -- 60% (rueda interna tambien empuja)
                else -- Solo atrás
                    dir_izq  <= '1'; dir_der  <= '0';
                    duty_izq <= std_logic_vector(to_unsigned(153, 8)); -- 60%
                    duty_der <= std_logic_vector(to_unsigned(153, 8));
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

        -- [v3] Impulso de arranque (vence la friccion estatica); META queda detenido
        if (kick = '1') and (est_act /= ST_META) then
            duty_izq <= std_logic_vector(to_unsigned(255, 8));
            duty_der <= std_logic_vector(to_unsigned(255, 8));
        end if;
    end process;

    estado <= est_act;
end architecture rtl;