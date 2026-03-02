/*
================================================================================
  
		 		S8

  Hotel "La Ultima Oportunidad" - San Pedro de Atacama
 

  Objetos que debemos crear y tener en cuenta :

  CASO 1:

    -- Trigger que actualiza TOTAL_CONSUMOS cada vez que cambia algo en CONSUMOO
    -- Bloque de prueba: verifico que el trigger responde bien al insert, delete y update

  CASO 2:

    - PKG_HOTEL          : package publico con FN_TOURS y v_monto_tours
    - FN_AGENCIA         : funcion almacenada, agencia del huesped
    - FN_CONSUMOS        : funcion almacenada, consumos totales del huesped
    - SP_PROCESO_COBRO   : Es el procedimiento principal de cobranza diaria

  REGLAS DE NEGOCIO:
    - Alojamiento = SUM((valor_habitacion + valor_minibar) * estadia) [USD]
    - Tours       = SUM(num_personas * valor_tour) via PKG_HOTEL       [USD]
    - Personas    = SUM(num_personas en tours) * $35.000              [pesos]
    - Subtotal    = (alojamiento + consumos + tours) * tc + personas  [pesos]
    - Desc_consumos = consumos_pesos * pct segun los TRAMOS_CONSUMOS
    - Desc_agencia  = subtotal * 0.12 solo si agencia = VIAJES ALBERTI
    - Total = subtotal - desc_consumos - desc_agencia
    - Todos los valores almacenados en pesos, redondeados a entero

  EJECUCION DEL PROCESO:
    BEGIN
        SP_PROCESO_COBRO(TO_DATE('18/08/2021','DD/MM/YYYY'), 915);
    END;
    /
================================================================================
*/


-- ============================================================

-- SECCION 1 - TRIGGER: TR_ACTUALIZA_TOTAL_CONSUMOS
-- Mantiene sincronizada la tabla TOTAL_CONSUMOS cada vez
-- que se modifica un registro en CONSUMO:
--   INSERT: suma el nuevo monto al acumulado del huesped.
--           Si el huesped no tenia fila aun, la crea.
--   UPDATE: ajusta el acumulado con la diferencia
--           (nuevo_monto - viejo_monto).
--   DELETE: resta el monto eliminado del acumulado.

-- ============================================================

CREATE OR REPLACE TRIGGER TR_ACTUALIZA_TOTAL_CONSUMOS
AFTER INSERT OR UPDATE OR DELETE ON CONSUMO
FOR EACH ROW
BEGIN

    IF INSERTING THEN
        -- Intento actualizar el total existente del huesped.
        -- Si no tiene fila aun en TOTAL_CONSUMOS, se le crea.
        UPDATE TOTAL_CONSUMOS
        SET    monto_consumos = monto_consumos + :NEW.monto
        WHERE  id_huesped = :NEW.id_huesped;

        IF SQL%ROWCOUNT = 0 THEN
            INSERT INTO TOTAL_CONSUMOS (id_huesped, monto_consumos)
            VALUES (:NEW.id_huesped, :NEW.monto);
        END IF;

    ELSIF UPDATING THEN
        -- Sumo la diferencia: si el nuevo monto es menor, resta ;
        -- si es mayor, suma. Se abarcan ambos casos con una sola operacion .
        UPDATE TOTAL_CONSUMOS
        SET    monto_consumos = monto_consumos + (:NEW.monto - :OLD.monto)
        WHERE  id_huesped = :NEW.id_huesped;

    ELSIF DELETING THEN
        -- Aqui restamos el monto del  consumo que se esta eliminando
        UPDATE TOTAL_CONSUMOS
        SET    monto_consumos = monto_consumos - :OLD.monto
        WHERE  id_huesped = :OLD.id_huesped;

    END IF;

END TR_ACTUALIZA_TOTAL_CONSUMOS;
/


-- ============================================================

-- SECCION 1 - BLOQUE ANONIMO DE PRUEBA DEL TRIGGER

--   1) INSERT: nuevo consumo con id = MAX+1, cliente 340006,
--              reserva 1587, monto USD 150
--   2) DELETE: elimina el consumo con id 11473
--   3) UPDATE: actualiza a USD 95 el consumo con id 10688
-- El trigger actualiza el TOTAL_CONSUMOS automaticamente en
-- cada operacion sin necesidad de algún código adicional.

-- ============================================================

DECLARE
    v_max_id NUMBER;
BEGIN
    -- Calculo el próximo id disponible en CONSUMO
    SELECT MAX(id_consumo) INTO v_max_id FROM CONSUMO;

    -- 1. Nuevo consumo: activa el INSERT del trigger
    --    TOTAL_CONSUMOS de 340006 incrementa en 150 USD
    INSERT INTO CONSUMO (id_consumo, id_reserva, id_huesped, monto)
    VALUES (v_max_id + 1, 1587, 340006, 150);

    -- 2. Elimina consumo 11473: activa el DELETE del trigger
    --    TOTAL_CONSUMOS de 340004 disminuye en 63 USD
    DELETE FROM CONSUMO WHERE id_consumo = 11473;

    -- 3. Actualiza consumo 10688 a 95: activa el UPDATE del trigger
    --    TOTAL_CONSUMOS de 340008 se ajusta: baja 117 y sube 95
    UPDATE CONSUMO SET monto = 95 WHERE id_consumo = 10688;

    COMMIT;
END;
/


-- ============================================================

-- SECCION 2 - PACKAGE: PKG_HOTEL (especificacion)
-- A continuación expongo la funcion y la variable que usa 
-- el procedimiento principal:
--
-- FN_TOURS(p_id_huesped): retorna en dolares el costo total
--   de los tours tomados por el huesped.
--   La formula  sería: SUM(num_personas * valor_tour).
--   Me va a devolver 0 si no tiene tours registrados.
--
-- v_monto_tours: variable publica que almacena el resultado
--   del ultimo llamado a FN_TOURS.

-- ============================================================

CREATE OR REPLACE PACKAGE PKG_HOTEL AS

    -- Variable publica: queda disponible despues de llamar FN_TOURS
    v_monto_tours NUMBER;

    -- Funcion publica: costo en USD de los tours que haga uso el huesped
    FUNCTION FN_TOURS(p_id_huesped IN NUMBER) RETURN NUMBER;

END PKG_HOTEL;
/


CREATE OR REPLACE PACKAGE BODY PKG_HOTEL AS

    FUNCTION FN_TOURS(p_id_huesped IN NUMBER) RETURN NUMBER IS
        v_total NUMBER := 0;
    BEGIN
        -- multiplico personas por valor del tour y sumo todo. 
	-- Si no tiene tours el NVL me devuelve 0
        SELECT NVL(SUM(ht.num_personas * t.valor_tour), 0)
        INTO   v_total
        FROM   HUESPED_TOUR ht
        JOIN   TOUR t ON t.id_tour = ht.id_tour
        WHERE  ht.id_huesped = p_id_huesped;

        -- Actualizo la variable publica del package
        v_monto_tours := v_total;
        RETURN v_total;

    EXCEPTION
        WHEN NO_DATA_FOUND THEN
            v_monto_tours := 0;
            RETURN 0;
        WHEN OTHERS THEN
            v_monto_tours := 0;
            RETURN 0;
    END FN_TOURS;

END PKG_HOTEL;
/


-- ============================================================

-- SECCION 2 - FUNCION ALMACENADA: FN_AGENCIA
-- Recibe el id del huesped y retorna el nombre de la agencia
-- a través de la cuál realizo su reserva.
-- Si no tiene agencia o ocurre cualquier error, se registra el
-- detalle en REG_ERRORES (usando sq_error.NEXTVAL como PK)
-- y retorna el texto 'NO REGISTRA AGENCIA'.

-- ============================================================

CREATE OR REPLACE FUNCTION FN_AGENCIA(p_id_huesped IN NUMBER)
RETURN VARCHAR2 AS
    v_agencia   VARCHAR2(35);
    v_msg_error VARCHAR2(300);
BEGIN
    -- Obtengo el nombre de agencia via JOIN huesped -> agencia
    SELECT a.nom_agencia
    INTO   v_agencia
    FROM   HUESPED h
    JOIN   AGENCIA a ON a.id_agencia = h.id_agencia
    WHERE  h.id_huesped = p_id_huesped;

    RETURN v_agencia;

EXCEPTION
    WHEN OTHERS THEN
        -- SQLERRM no puede usarse directamente en VALUES de un INSERT.
        -- Se asigna primero a una variable PL/SQL para poder usarla en SQL.
        v_msg_error := SQLERRM;
        INSERT INTO REG_ERRORES (id_error, nomsubprograma, msg_error)
        VALUES (
        sq_error.NEXTVAL,
            'Error en la función FN_AGENCIA al recuperar la agencia del huesped con id '
                || p_id_huesped,
            v_msg_error
        );
        RETURN 'NO REGISTRA AGENCIA';
END FN_AGENCIA;
/


-- ============================================================

-- SECCION 2 - FUNCION ALMACENADA: FN_CONSUMOS
-- Recibe el id del huesped y retorna su monto total de
-- consumos en dolares desde la tabla TOTAL_CONSUMOS.
-- Si el huesped no tiene consumos (NO_DATA_FOUND) o hay
-- cualquier otro error, registra en REG_ERRORES y retorna 0, esto 
-- permite que el proceso siga su curso y no se detenga por algún Buggs.

-- ============================================================

CREATE OR REPLACE FUNCTION FN_CONSUMOS(p_id_huesped IN NUMBER)
RETURN NUMBER AS
    v_monto     NUMBER;
    v_msg_error VARCHAR2(300);
BEGIN
    -- Consulta exclusivamente sobre TOTAL_CONSUMOS
    -- segun lo especificado en la pauta
    SELECT monto_consumos
    INTO   v_monto
    FROM   TOTAL_CONSUMOS
    WHERE  id_huesped = p_id_huesped;

    RETURN NVL(v_monto, 0);

EXCEPTION
    WHEN NO_DATA_FOUND THEN
        -- SQLERRM no se puede poner directo en el INSERT, 
        -- hay que guardarlo en una variable primero.
        -- Se asigna primero a una variable PL/SQL para poder usarla en SQL.
        v_msg_error := SQLERRM;
        INSERT INTO REG_ERRORES (id_error, nomsubprograma, msg_error)
        VALUES (
            sq_error.NEXTVAL,
            'Error en la función FN_CONSUMOS al recuperar los consumos del cliente con Id '
                || p_id_huesped,
            v_msg_error
        );
        RETURN 0;
    WHEN OTHERS THEN
        v_msg_error := SQLERRM;
        INSERT INTO REG_ERRORES (id_error, nomsubprograma, msg_error)
        VALUES (
        sq_error.NEXTVAL,
        'Error en la función FN_CONSUMOS al recuperar los consumos del cliente con Id '
                || p_id_huesped,
            v_msg_error
        );
        RETURN 0;
END FN_CONSUMOS;
/


-- ============================================================

-- SP_PROCESO_COBRO: recorro los huespedes que se van en p_fecha, calculo
-- lo que debe cada uno y lo guardo. Primero borro lo anterior para no
-- mezclar resultados de corridas distintas.
--
-- En el cursor tuve que separar alojamiento y tours en consultas independientes.
-- Si hago un solo JOIN entre DETALLE_RESERVA y HUESPED_TOUR, cuando el huesped
-- tiene varias habitaciones y varios tours los montos se multiplican mal, se genera un problema.
-- Con cada consulta por su lado, cada una agrupa bien y listo
--
-- Parametros:
--   p_fecha : fecha de salida a procesar (ej: 18/08/2021)
--   p_tc    : tipo de cambio USD/pesos   (ej: 915)

-- ============================================================

CREATE OR REPLACE PROCEDURE SP_PROCESO_COBRO(
    p_fecha IN DATE,
    p_tc    IN NUMBER
) AS

    CURSOR c_huespedes IS
        SELECT
            h.id_huesped,
            SUBSTR(
                h.appat_huesped || ' ' || h.apmat_huesped
                || ' ' || h.nom_huesped, 1, 60
            )                         AS nombre,
            aloj.alojamiento_usd,
            NVL(pers.num_personas, 0) AS num_personas
        FROM HUESPED h
        -- Subquery alojamiento: calcula (valor_hab + valor_minibar)
        -- * estadia sumado por huesped, solo para salidas en p_fecha
        JOIN (
            SELECT r.id_huesped,
                   SUM((hab.valor_habitacion + hab.valor_minibar)
                       * r.estadia) AS alojamiento_usd
            FROM   RESERVA r
            JOIN   DETALLE_RESERVA dr ON dr.id_reserva    = r.id_reserva
            JOIN   HABITACION hab     ON hab.id_habitacion = dr.id_habitacion
            WHERE  r.ingreso + r.estadia = p_fecha
            GROUP BY r.id_huesped
        ) aloj ON aloj.id_huesped = h.id_huesped
        -- Subquery personas: total de personas en todos los tours
        -- del huesped, base para el cargo de $35.000 por persona
        LEFT JOIN (
            SELECT id_huesped, SUM(num_personas) AS num_personas
            FROM   HUESPED_TOUR
            GROUP BY id_huesped
        ) pers ON pers.id_huesped = h.id_huesped
        ORDER BY h.id_huesped;

    -- Variables de calculo (todo en pesos al momento de usar)
    v_agencia           VARCHAR2(35);
    v_consumos_usd      NUMBER;
    v_tours_usd         NUMBER;
    v_alojamiento_pesos NUMBER;
    v_consumos_pesos    NUMBER;
    v_tours_pesos       NUMBER;
    v_personas_pesos    NUMBER;
    v_subtotal_pesos    NUMBER;
    v_pct_consumos      NUMBER;
    v_desc_consumos     NUMBER;
    v_desc_agencia      NUMBER;
    v_total             NUMBER;

BEGIN

    -- Limpio los resultados previos del proceso anterior
    DELETE FROM DETALLE_DIARIO_HUESPEDES;
    DELETE FROM REG_ERRORES;

    FOR reg IN c_huespedes LOOP

        -- Agencia del huesped: FN_AGENCIA graba en REG_ERRORES
        -- si el huesped no tiene agencia registrada
        v_agencia := FN_AGENCIA(reg.id_huesped);

        -- Consumos en USD desde TOTAL_CONSUMOS: FN_CONSUMOS
        -- graba en REG_ERRORES si no encuentra al huesped
        v_consumos_usd := FN_CONSUMOS(reg.id_huesped);

        -- Tours en USD usando el constructor del package.
        -- El resultado queda disponible en PKG_HOTEL.v_monto_tours
        v_tours_usd := PKG_HOTEL.FN_TOURS(reg.id_huesped);

        -- Convierto a pesos chilenos segun tipo de cambio vigente
        v_alojamiento_pesos := ROUND(reg.alojamiento_usd * p_tc);
        v_consumos_pesos    := ROUND(v_consumos_usd      * p_tc);
        v_tours_pesos       := ROUND(v_tours_usd         * p_tc);

        -- Cargo por personas: $35.000 pesos por cada persona
        -- registrada en los tours del huesped
        v_personas_pesos := reg.num_personas * 35000;

        -- Subtotal: suma de todos los componentes en pesos
        v_subtotal_pesos := v_alojamiento_pesos
                          + v_consumos_pesos
                          + v_tours_pesos
                          + v_personas_pesos;

        -- Porcentaje de descuento sobre consumos segun tabla de tramos.
        -- Se busca el tramo en que cae el monto de consumos en USD.
        -- Si cae fuera de rango se asigna 0 para no detener el proceso.
        BEGIN
            SELECT NVL(pct, 0)
            INTO   v_pct_consumos
            FROM   TRAMOS_CONSUMOS
            WHERE  v_consumos_usd BETWEEN vmin_tramo AND vmax_tramo;
        EXCEPTION
            WHEN NO_DATA_FOUND THEN
                -- Consumo fuera del rango definido: sin descuento
                v_pct_consumos := 0;
            WHEN OTHERS THEN
                v_pct_consumos := 0;
        END;

        -- calculo cuanto le descuento según el tramo que le toco al huesped
        v_desc_consumos := ROUND(v_consumos_pesos * v_pct_consumos);

        -- Descuento de agencia: 12% del subtotal unicamente
        -- para reservas realizaadas a traves de 'VIAJES ALBERTI'
        IF v_agencia = 'VIAJES ALBERTI' THEN
            v_desc_agencia := ROUND(v_subtotal_pesos * 0.12);
        ELSE
            v_desc_agencia := 0;
        END IF;

        -- Total final: Sería el subtotal menos los dos descuentos aplicados
        v_total := v_subtotal_pesos - v_desc_consumos - v_desc_agencia;

        -- Grabo el resultado del huesped en la tabla de cobro diario
        INSERT INTO DETALLE_DIARIO_HUESPEDES (
            id_huesped,
            nombre,
            agencia,
            alojamiento,
            consumos,
            tours,
            subtotal_pago,
            descuento_consumos,
            descuentos_agencia,
            total
        ) VALUES (
            reg.id_huesped,
            reg.nombre,
            v_agencia,
            v_alojamiento_pesos,
            v_consumos_pesos,
            v_tours_pesos,
            v_subtotal_pesos,
            v_desc_consumos,
            v_desc_agencia,
            v_total
        );

    END LOOP;

    COMMIT;

EXCEPTION
    WHEN OTHERS THEN
        ROLLBACK;
        RAISE;

END SP_PROCESO_COBRO;
/


-- ============================================================

-- EJECUCION PRINCIPAL - CASO 2
-- Fecha simulada: 18/08/2021 ingresada como parámetro
-- Tipo de cambio: $915 por dolar ingresado como parámetro.

-- ============================================================
BEGIN
    SP_PROCESO_COBRO(TO_DATE('18/08/2021', 'DD/MM/YYYY'), 915);
END;
/


-- ============================================================

-- VERIFICACION CASO 1
-- Estado final de CONSUMO y TOTAL_CONSUMOS para los
-- huéspedes involucrados en el bloque de prueba del trigger.

-- ============================================================

SELECT id_consumo, id_reserva, id_huesped, monto
FROM   CONSUMO
WHERE  id_huesped IN (340003, 340004, 340006, 340008, 340009)
ORDER BY id_huesped, id_consumo;

SELECT id_huesped, monto_consumos
FROM   TOTAL_CONSUMOS
WHERE  id_huesped IN (340003, 340004, 340006, 340008, 340009)
ORDER BY id_huesped;


-- ============================================================

-- VERIFICACION CASO 2
-- Resultado almacenado en DETALLE_DIARIO_HUESPEDES y errores
-- capturados en REG_ERRORES.

-- ============================================================

SELECT
    id_huesped,
    nombre,
    agencia,
    alojamiento,
    consumos,
    tours,
    subtotal_pago,
    descuento_consumos,
    descuentos_agencia,
    total
FROM   DETALLE_DIARIO_HUESPEDES
ORDER BY id_huesped;

SELECT id_error, nomsubprograma, msg_error
FROM   REG_ERRORES
ORDER BY id_error;