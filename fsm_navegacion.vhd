-- fsm_navegacion: maquina de estados del robot seguidor de luz.
-- Estados: 1 BUSCAR, 2 SEGUIR, 3 ESQUIVA, 4 GIRO (escape de atasco), 5 META,
--          6 RODEO y 7 CORRIGE (se muestran en el display como 2 y 3).
-- Entradas: sensores de luz (luz), ultrasonicos (obs y obs_d diagonales) y atasco.
-- Salidas: estado para el display, direccion y PWM de cada motor.
-- Prioridad: META > atasco > obstaculo frontal > obstaculos laterales > luz.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity fsm_navegacion is
    port (
        clk      : in  std_logic;
        rst      : in  std_logic;
        tick_ms  : in  std_logic;
        luz      : in  std_logic_vector(3 downto 0);
        obs      : in  std_logic_vector(3 downto 0);
        obs_d    : in  std_logic_vector(1 downto 0);
        cerca_f  : in  std_logic;
        atasco   : in  std_logic;
        estado   : out std_logic_vector(3 downto 0);
        wd_en    : out std_logic;
        wd_clr   : out std_logic;
        dir_izq  : out std_logic;
        dir_der  : out std_logic;
        duty_izq : out std_logic_vector(7 downto 0);
        duty_der : out std_logic_vector(7 downto 0)
    );
end entity fsm_navegacion;

architecture rtl of fsm_navegacion is
    constant ST_BUSCAR  : std_logic_vector(3 downto 0) := "0001";
    constant ST_SEGUIR  : std_logic_vector(3 downto 0) := "0010";
    constant ST_ESQUIVA : std_logic_vector(3 downto 0) := "0011";
    constant ST_GIRO    : std_logic_vector(3 downto 0) := "0100";
    constant ST_META    : std_logic_vector(3 downto 0) := "0101";
    constant ST_RODEO   : std_logic_vector(3 downto 0) := "0110";
    constant ST_CORRIGE : std_logic_vector(3 downto 0) := "0111";

    -- ajustes de potencia y tiempos (duty 0..255, tiempos en ms)
    constant DUTY_GIRO_LUZ : natural := 230;

    constant T_CRUCE_MS    : natural := 600;
    constant T_VENTANA_MS  : natural := 1500;

    constant META_TRASERA     : boolean := true;
    constant T_ARMADO_MS      : natural := 2000;
    constant T_CONF_TRAS_MS   : natural := 150;

    constant T_RETRO_MS     : natural := 300;

    constant T_PASO_MS      : natural := 120;
    constant T_PAUSA_MS     : natural := 260;
    constant N_LIBRES       : natural := 3;

    constant MAX_PASOS      : natural := 16;
    constant T_KICK_RETRO_MS : natural := 200;
    constant T_KICK_PASO_MS : natural := 100;
    constant WD_EN_ESQUIVA  : boolean := false;
    constant T_RODEO_MS     : natural := 1200;
    constant DUTY_RETRO     : natural := 230;
    constant DUTY_GIRO_ESQ  : natural := 220;
    constant DUTY_GIRO_FUERTE : natural := 230;
    constant DUTY_RODEO     : natural := 204;
    constant DUTY_CORR_EXT  : natural := 204;
    constant DUTY_CORR_INT  : natural := 153;

    -- DIAG_EN: usa los sensores diagonales junto con los laterales
    constant DIAG_EN : boolean := true;

    -- BUSCA_TRAS_GIRO: despues del estado 4 busca la luz antes de avanzar
    constant BUSCA_TRAS_GIRO : boolean := true;

    -- INVERTIR_EVASION: invierte el lado de giro al esquivar (estado 3 y 7)
    constant INVERTIR_EVASION : boolean := true;

    constant MOSTRAR_ESTADOS_NUEVOS : boolean := false;

    signal est_act : std_logic_vector(3 downto 0) := ST_BUSCAR;
    signal ob      : std_logic_vector(3 downto 0);
    type fase_t is (F_RETRO, F_PASO, F_PAUSA);
    signal fase    : fase_t := F_RETRO;
    signal pasos   : integer range 0 to MAX_PASOS := 0;
    signal libre_cnt : integer range 0 to N_LIBRES := 0;
    signal ms_giro : integer range 0 to 1400 := 0;
    signal giro_der : std_logic := '1';

    signal est_prev : std_logic_vector(3 downto 0) := "0000";
    signal ms_kick  : integer range 0 to 255 := 0;
    signal kick     : std_logic := '1';
    signal ms_ini   : integer range 0 to 255 := 0;
    signal ini      : std_logic := '1';
    signal ms_arm   : integer range 0 to 2000 := 0;
    signal ms_tras  : integer range 0 to 255 := 0;
    signal meta_tras : std_logic := '0';
    signal ultimo_lado : std_logic := '1';
    signal lado_valido : std_logic := '0';
    signal ms_lado     : integer range 0 to 2000 := 2000;
    signal ms_cruce    : integer range 0 to 1000 := 1000;
    signal cruce       : std_logic := '0';
    signal buscar_forzado : std_logic := '0';
begin

    -- obstaculos efectivos: cada lateral suma su diagonal
    ob(0) <= obs(0);
    ob(1) <= (obs(1) or obs_d(0)) when DIAG_EN else obs(1);
    ob(2) <= (obs(2) or obs_d(1)) when DIAG_EN else obs(2);
    ob(3) <= obs(3);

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

    -- impulso inicial para vencer la friccion de los motores
    kick <= '1' when ms_kick < 200 else '0';
    ini  <= '1' when ms_ini < 200 else '0';
    cruce <= '1' when ms_cruce < T_CRUCE_MS else '0';

    -- META: luz trasera confirmada, activa solo despues del armado
    meta_tras <= '1' when META_TRASERA and (ms_arm >= T_ARMADO_MS) and (ms_tras >= T_CONF_TRAS_MS) else '0';
    process(clk)
    begin
        if rising_edge(clk) then
            if rst = '1' then
                ms_arm  <= 0;
                ms_tras <= 0;
            else
                if (tick_ms = '1') and (ms_arm < T_ARMADO_MS) then
                    ms_arm <= ms_arm + 1;
                end if;
                if luz(3) = '1' then
                    if (tick_ms = '1') and (ms_tras < T_CONF_TRAS_MS) then
                        ms_tras <= ms_tras + 1;
                    end if;
                else
                    ms_tras <= 0;
                end if;
            end if;
        end if;
    end process;

    process(clk)
        variable hay_luz  : boolean;
        variable luz_ok   : boolean;
        variable u_atasco : boolean;
        variable lado_libre : boolean;
    begin
        if rising_edge(clk) then
            if rst = '1' then
                est_act <= ST_BUSCAR;
                ms_giro <= 0;
                fase <= F_RETRO;
                pasos <= 0;
                libre_cnt <= 0;
                giro_der <= '1';
                buscar_forzado <= '0';
                ultimo_lado <= '1';
                lado_valido <= '0';
                ms_lado     <= 2000;
                ms_cruce    <= T_CRUCE_MS;
            else

                if (tick_ms = '1') and (ms_cruce < T_CRUCE_MS) then
                    ms_cruce <= ms_cruce + 1;
                end if;
                if (luz(1) = '1') or (luz(2) = '1') then
                    ms_lado <= 0;
                elsif (tick_ms = '1') and (ms_lado < 2000) then
                    ms_lado <= ms_lado + 1;
                end if;
                if luz(2) = '1' then
                    if (lado_valido = '1') and (ultimo_lado = '0') and (ms_lado < T_VENTANA_MS) then
                        ms_cruce <= 0;
                    end if;
                    ultimo_lado <= '1';
                    lado_valido <= '1';
                elsif luz(1) = '1' then
                    if (lado_valido = '1') and (ultimo_lado = '1') and (ms_lado < T_VENTANA_MS) then
                        ms_cruce <= 0;
                    end if;
                    ultimo_lado <= '0';
                    lado_valido <= '1';
                end if;

                -- condiciones de luz y de atasco
                hay_luz  := (luz(2 downto 0) /= "000");
                luz_ok   := (luz(0) = '1') or ((luz(1) = '1') and (luz(2) = '1'));

                u_atasco := (obs(0) = '1') and (obs(1) = '1') and (obs(2) = '1');

                case est_act is
                    when ST_META =>
                        est_act <= ST_META;

                    -- GIRO: retrocede y gira en su sitio, luego vuelve a BUSCAR
                    when ST_GIRO =>
                        if meta_tras = '1' then
                            est_act <= ST_META;
                            ms_giro <= 0;
                        elsif tick_ms = '1' then
                            if (ms_giro < 800) and (ob(3) = '1') then
                                ms_giro <= 800;
                            elsif ms_giro >= 1400 then
                                ms_giro <= 0;
                                est_act <= ST_BUSCAR;
                                if BUSCA_TRAS_GIRO then
                                    buscar_forzado <= '1';
                                end if;
                            else
                                ms_giro <= ms_giro + 1;
                            end if;
                        end if;

                    -- ESQUIVA: retrocede, gira por pasos midiendo el frente y avanza al encontrar hueco
                    when ST_ESQUIVA =>

                        if meta_tras = '1' then
                            est_act <= ST_META;
                            ms_giro <= 0;
                        elsif atasco = '1' then
                            est_act <= ST_GIRO;
                            ms_giro <= 0;
                        else
                            if fase = F_RETRO then

                                if (ob(1) = '1') and (ob(2) = '0') then
                                    giro_der <= '1';
                                elsif (ob(2) = '1') and (ob(1) = '0') then
                                    giro_der <= '0';
                                end if;
                            else

                                if (giro_der = '1') and (ob(2) = '1') and (ob(1) = '0') then
                                    giro_der <= '0';
                                elsif (giro_der = '0') and (ob(1) = '1') and (ob(2) = '0') then
                                    giro_der <= '1';
                                end if;
                            end if;
                            if giro_der = '1' then
                                lado_libre := (ob(2) = '0');
                            else
                                lado_libre := (ob(1) = '0');
                            end if;
                            if tick_ms = '1' then
                                case fase is
                                    when F_RETRO =>
                                        if (ob(3) = '1') or (ms_giro >= T_RETRO_MS) then
                                            fase <= F_PASO;
                                            ms_giro <= 0;
                                        else
                                            ms_giro <= ms_giro + 1;
                                        end if;
                                    when F_PASO =>
                                        if ms_giro >= T_PASO_MS then
                                            fase <= F_PAUSA;
                                            ms_giro <= 0;
                                            if pasos < MAX_PASOS then
                                                pasos <= pasos + 1;
                                            end if;
                                        else
                                            ms_giro <= ms_giro + 1;
                                        end if;
                                    when F_PAUSA =>
                                        if ms_giro >= T_PAUSA_MS then
                                            ms_giro <= 0;
                                            if (ob(0) = '0') and lado_libre then
                                                if (libre_cnt + 1) >= N_LIBRES then
                                                    est_act <= ST_RODEO;
                                                else
                                                    libre_cnt <= libre_cnt + 1;
                                                    fase <= F_PASO;
                                                end if;
                                            else
                                                libre_cnt <= 0;
                                                if pasos >= MAX_PASOS then
                                                    est_act <= ST_GIRO;
                                                else
                                                    fase <= F_PASO;
                                                end if;
                                            end if;
                                        else
                                            ms_giro <= ms_giro + 1;
                                        end if;
                                end case;
                            end if;
                        end if;

                    -- BUSCAR, SEGUIR, RODEO y CORRIGE: decide el siguiente estado por prioridad
                    when others =>

                        if meta_tras = '1' then
                            est_act <= ST_META;
                            ms_giro <= 0;
                            buscar_forzado <= '0';
                        elsif (atasco = '1') or u_atasco then
                            est_act <= ST_GIRO;
                            ms_giro <= 0;
                            buscar_forzado <= '0';
                        elsif ob(0) = '1' then
                            est_act  <= ST_ESQUIVA;
                            ms_giro  <= 0;
                            fase     <= F_RETRO;
                            pasos    <= 0;
                            libre_cnt <= 0;
                            giro_der <= ultimo_lado;
                            buscar_forzado <= '0';
                        elsif (ob(1) = '1') or (ob(2) = '1') then
                            est_act <= ST_CORRIGE;
                            ms_giro <= 0;
                        elsif (est_act = ST_RODEO) and (ms_giro < T_RODEO_MS) then
                            if tick_ms = '1' then
                                ms_giro <= ms_giro + 1;
                            end if;
                        elsif hay_luz and ((buscar_forzado = '0') or luz_ok) then
                            est_act <= ST_SEGUIR;
                            ms_giro <= 0;
                            buscar_forzado <= '0';
                        else
                            est_act <= ST_BUSCAR;
                            ms_giro <= 0;
                        end if;
                end case;
            end if;
        end if;
    end process;

    -- watchdog externo (solo si WD_EN_ESQUIVA)
    wd_en  <= '1' when (WD_EN_ESQUIVA and (est_act = ST_ESQUIVA)) else '0';
    wd_clr <= '0' when (WD_EN_ESQUIVA and (est_act = ST_ESQUIVA)) else '1';

    -- salidas a los motores segun el estado
    process(est_act, luz, ob, ms_giro, kick, ini, ultimo_lado, cruce, giro_der, fase)
    begin
        dir_izq  <= '1';
        dir_der  <= '1';
        duty_izq <= std_logic_vector(to_unsigned(0, 8));
        duty_der <= std_logic_vector(to_unsigned(0, 8));

        case est_act is
            when ST_BUSCAR =>
                if cruce = '1' then
                    dir_izq  <= '1'; dir_der  <= '1';
                    duty_izq <= std_logic_vector(to_unsigned(204, 8));
                    duty_der <= std_logic_vector(to_unsigned(204, 8));
                else
                    if ultimo_lado = '1' then
                        dir_izq <= '1'; dir_der <= '0';
                    else
                        dir_izq <= '0'; dir_der <= '1';
                    end if;
                    duty_izq <= std_logic_vector(to_unsigned(DUTY_GIRO_LUZ, 8));
                    duty_der <= std_logic_vector(to_unsigned(DUTY_GIRO_LUZ, 8));
                end if;

            when ST_SEGUIR =>
                if (luz(0) = '1') or ((luz(1) = '1') and (luz(2) = '1')) or (cruce = '1') then
                    dir_izq  <= '1'; dir_der  <= '1';
                    duty_izq <= std_logic_vector(to_unsigned(204, 8));
                    duty_der <= std_logic_vector(to_unsigned(204, 8));
                elsif luz(1) = '1' then
                    dir_izq  <= '0'; dir_der  <= '1';
                    duty_izq <= std_logic_vector(to_unsigned(DUTY_GIRO_LUZ, 8));
                    duty_der <= std_logic_vector(to_unsigned(DUTY_GIRO_LUZ, 8));
                elsif luz(2) = '1' then
                    dir_izq  <= '1'; dir_der  <= '0';
                    duty_izq <= std_logic_vector(to_unsigned(DUTY_GIRO_LUZ, 8));
                    duty_der <= std_logic_vector(to_unsigned(DUTY_GIRO_LUZ, 8));
                else
                    if ultimo_lado = '1' then
                        dir_izq <= '1'; dir_der <= '0';
                    else
                        dir_izq <= '0'; dir_der <= '1';
                    end if;
                    duty_izq <= std_logic_vector(to_unsigned(DUTY_GIRO_LUZ, 8));
                    duty_der <= std_logic_vector(to_unsigned(DUTY_GIRO_LUZ, 8));
                end if;

            when ST_ESQUIVA =>

                if fase = F_RETRO then
                    dir_izq <= '0'; dir_der <= '0';
                    duty_izq <= std_logic_vector(to_unsigned(DUTY_RETRO, 8));
                    duty_der <= std_logic_vector(to_unsigned(DUTY_RETRO, 8));
                elsif fase = F_PASO then
                    if (giro_der = '1') xor INVERTIR_EVASION then
                        dir_izq <= '1'; dir_der <= '0';
                    else
                        dir_izq <= '0'; dir_der <= '1';
                    end if;
                    duty_izq <= std_logic_vector(to_unsigned(DUTY_GIRO_ESQ, 8));
                    duty_der <= std_logic_vector(to_unsigned(DUTY_GIRO_ESQ, 8));
                end if;

            when ST_GIRO =>
                if ms_giro < 800 then
                    dir_izq <= '0'; dir_der <= '0';
                else
                    dir_izq <= '0'; dir_der <= '1';
                end if;
                duty_izq <= std_logic_vector(to_unsigned(DUTY_GIRO_FUERTE, 8));
                duty_der <= std_logic_vector(to_unsigned(DUTY_GIRO_FUERTE, 8));

            when ST_RODEO =>
                dir_izq <= '1'; dir_der <= '1';
                duty_izq <= std_logic_vector(to_unsigned(DUTY_RODEO, 8));
                duty_der <= std_logic_vector(to_unsigned(DUTY_RODEO, 8));

            when ST_CORRIGE =>

                dir_izq <= '1'; dir_der <= '1';
                duty_izq <= std_logic_vector(to_unsigned(DUTY_CORR_EXT, 8));
                duty_der <= std_logic_vector(to_unsigned(DUTY_CORR_EXT, 8));

                if (ob(1) = '1') and (ob(2) = '0') then
                    if INVERTIR_EVASION then
                        dir_izq  <= '0';
                        duty_izq <= std_logic_vector(to_unsigned(DUTY_CORR_INT, 8));
                    else
                        dir_der  <= '0';
                        duty_der <= std_logic_vector(to_unsigned(DUTY_CORR_INT, 8));
                    end if;
                elsif (ob(2) = '1') and (ob(1) = '0') then
                    if INVERTIR_EVASION then
                        dir_der  <= '0';
                        duty_der <= std_logic_vector(to_unsigned(DUTY_CORR_INT, 8));
                    else
                        dir_izq  <= '0';
                        duty_izq <= std_logic_vector(to_unsigned(DUTY_CORR_INT, 8));
                    end if;
                end if;

            when others =>
                duty_izq <= std_logic_vector(to_unsigned(0, 8));
                duty_der <= std_logic_vector(to_unsigned(0, 8));
        end case;

        -- impulso al 100% en arranque, GIRO y pasos de ESQUIVA
        if (est_act /= ST_META) and
           ((ini = '1') or ((kick = '1') and (est_act = ST_GIRO)) or
            ((est_act = ST_ESQUIVA) and (((fase = F_RETRO) and (ms_giro < T_KICK_RETRO_MS)) or
                                         ((fase = F_PASO) and (ms_giro < T_KICK_PASO_MS))))) then
            duty_izq <= std_logic_vector(to_unsigned(255, 8));
            duty_der <= std_logic_vector(to_unsigned(255, 8));
        end if;
    end process;

    -- RODEO y CORRIGE se muestran como 2 y 3
    estado <= est_act when (MOSTRAR_ESTADOS_NUEVOS or (est_act <= ST_META)) else
              ST_SEGUIR when est_act = ST_RODEO else
              ST_ESQUIVA;
end architecture rtl;
