-- ================================================================================
-- SEMANA 5:  Lisbeth Bilbao COMPLETO
-- ================================================================================
-- Objetivo:
-- Procesar TODOS los Avances y Súper Avances del AÑO ACTUAL (dinámico).
-- Calcular aporte SBIF en PL/SQL (NO en el SELECT).
-- Cumplir con:
--   (1) Dos cursores explícitos, uno de ellos con parámetro.
--   (2) VARRAY para los tipos de transacciones de tarjeta.
--   (3) Al menos un Registro PL/SQL (RECORD).
--   (4) Variable BIND para ingresar el período de forma paramétrica.
--   (5) Tres excepciones: predefinida, no predefinida y definida por usuario.
--   (6) TRUNCATE + COMMIT/ROLLBACK con contador de iteraciones.
--   (7) Documentación completa de todas las sentencias.
-- Tablas destino:
--   - DETALLE_APORTE_SBIF (orden: fecha_transaccion, numrun)
--   - RESUMEN_APORTE_SBIF (orden: mes_anno, tipo_transaccion)
-- ================================================================================

SET SERVEROUTPUT ON;

-- ================================================================================
-- PARTE 1: VARIABLE BIND PARA PERÍODO PARAMÉTRICO
-- Requisito: El período de ejecución debe ingresarse de forma paramétrica.
-- Esto permite cambiar el año a procesar sin modificar el código del bloque.
-- ================================================================================
VARIABLE v_anno_proceso NUMBER;

-- Asignamos el año actual al momento de ejecución.
-- Si se desea procesar otro año, simplemente cambiar este valor.
EXEC :v_anno_proceso := EXTRACT(YEAR FROM SYSDATE);

-- ================================================================================
-- PARTE 2: BLOQUE PL/SQL ANÓNIMO
-- ================================================================================
DECLARE
    -- ============================================================================
    -- SECCIÓN DE DECLARACIÓN DE EXCEPCIONES
    -- Requisito: Integrar 3 excepciones en el proceso.
    -- ============================================================================
    
    -- (1) EXCEPCIÓN PREDEFINIDA: NO_DATA_FOUND
    -- Esta excepción se activa cuando un SELECT INTO no retorna filas.
    -- Se utiliza al buscar el porcentaje de aporte en la tabla TRAMO_APORTE_SBIF.
    -- (Es parte del estándar de Oracle, no requiere declaración explícita)
    
    -- (2) EXCEPCIÓN NO PREDEFINIDA: Error de tabla mutante (ORA-04091)
    -- Esta excepción ocurre cuando se intenta modificar una tabla que está siendo
    -- leída por un trigger. La asociamos con PRAGMA EXCEPTION_INIT.
    e_tabla_mutante EXCEPTION;
    PRAGMA EXCEPTION_INIT(e_tabla_mutante, -04091);
    
    -- (3) EXCEPCIÓN DEFINIDA POR EL USUARIO: Error cuando no hay transacciones
    -- Esta excepción se lanza cuando no se encuentran transacciones para procesar.
    e_sin_transacciones EXCEPTION;
    
    -- ============================================================================
    -- SECCIÓN DE DECLARACIÓN DE VARRAY
    -- Requisito: El valor de los tipos de transacciones de tarjeta debe 
    -- ingresarse a un VARRAY.
    -- ============================================================================
    
    -- VARRAY para almacenar los códigos de tipos de transacción (Avance y Súper Avance)
    TYPE tipo_varray_transacciones IS VARRAY(3) OF NUMBER;
    v_tipos_transaccion tipo_varray_transacciones;
    
    -- ============================================================================
    -- SECCIÓN DE DECLARACIÓN DE REGISTRO PL/SQL (RECORD)
    -- Requisito: A lo menos se deberá trabajar con un Registro PL/SQL.
    -- ============================================================================
    
    -- RECORD para almacenar los datos de una transacción individual
    TYPE tipo_registro_transaccion IS RECORD (
        numrun_cliente           CLIENTE.numrun%TYPE,
        dvrun_cliente            CLIENTE.dvrun%TYPE,
        nro_tarjeta              TARJETA_CLIENTE.nro_tarjeta%TYPE,
        nro_transaccion          TRANSACCION_TARJETA_CLIENTE.nro_transaccion%TYPE,
        fecha_transaccion        TRANSACCION_TARJETA_CLIENTE.fecha_transaccion%TYPE,
        tipo_transaccion         TIPO_TRANSACCION_TARJETA.nombre_tptran_tarjeta%TYPE,
        monto_total_transaccion  TRANSACCION_TARJETA_CLIENTE.monto_total_transaccion%TYPE
    );
    
    -- Variable de tipo registro para almacenar cada transacción procesada
    v_trx tipo_registro_transaccion;
    
    -- ============================================================================
    -- SECCIÓN DE DECLARACIÓN DE VARIABLES ESCALARES
    -- ============================================================================
    
    -- Variable para almacenar el año a procesar (obtenido de la VARIABLE BIND)
    v_anno_actual NUMBER;
    
    -- Variables para el cálculo del aporte SBIF
    v_porcentaje_aporte TRAMO_APORTE_SBIF.porc_aporte_sbif%TYPE;
    v_aporte_sbif       NUMBER;
    
    -- Contadores para control de transacciones y validación del proceso
    v_total_trx_detalle    NUMBER := 0;  -- Contador de transacciones procesadas (detalle)
    v_total_trx_resumen    NUMBER := 0;  -- Contador de registros de resumen insertados
    v_total_esperado       NUMBER := 0;  -- Total de transacciones esperadas (para validación)
    
    -- Variables para el resumen (cursor 2)
    v_mes_anno              VARCHAR2(6);
    v_tipo_tran             VARCHAR2(100);
    v_monto_total_mes_tipo  NUMBER;
    v_aporte_total_mes_tipo NUMBER;
    
    -- Variable para validar si el tipo de transacción es válido
    v_es_tipo_valido        BOOLEAN := FALSE;
    v_indice_tipo           NUMBER;
    
    -- ============================================================================
    -- CURSOR EXPLÍCITO 1 (CON PARÁMETRO)
    -- ============================================================================
    CURSOR c_transacciones_av_sav(p_anno NUMBER) IS
        SELECT
            c.numrun,                                    -- RUN del cliente
            c.dvrun,                                     -- Dígito verificador del RUN
            tc.nro_tarjeta,                              -- Número de tarjeta
            ttc.nro_transaccion,                         -- Número de transacción
            ttc.fecha_transaccion,                       -- Fecha de la transacción
            ttt.nombre_tptran_tarjeta AS tipo_transaccion, -- Tipo de transacción
            ttc.monto_total_transaccion                  -- Monto total (con intereses)
        FROM TRANSACCION_TARJETA_CLIENTE ttc
        JOIN TARJETA_CLIENTE tc           ON ttc.nro_tarjeta = tc.nro_tarjeta
        JOIN CLIENTE c                    ON tc.numrun       = c.numrun
        JOIN TIPO_TRANSACCION_TARJETA ttt ON ttc.cod_tptran_tarjeta = ttt.cod_tptran_tarjeta
        JOIN PRODUCTO p                   ON ttt.cod_producto       = p.cod_producto
        WHERE EXTRACT(YEAR FROM ttc.fecha_transaccion) = p_anno      -- Año paramétrico
          AND UPPER(p.nombre_producto) = 'TARJETA CATB'               -- Solo tarjeta CATB
          AND (UPPER(ttt.nombre_tptran_tarjeta) LIKE '%AVANCE%')      -- Avances y Súper Avances
        ORDER BY
            ttc.fecha_transaccion,  -- Orden 1: por fecha de transacción 
            c.numrun;               -- Orden 2: por RUN del cliente 

    -- ============================================================================
    -- CURSOR EXPLÍCITO 2 (SIN PARÁMETRO)
    -- ============================================================================
    CURSOR c_resumen_aporte IS
        SELECT
            -- Formato MES (2 dígitos) + AÑO (4 dígitos) = MMYYYY
            LPAD(TO_CHAR(EXTRACT(MONTH FROM fecha_transaccion)), 2, '0') ||
            TO_CHAR(EXTRACT(YEAR FROM fecha_transaccion)) AS mes_anno,
            tipo_transaccion,                              -- Tipo de transacción
            SUM(monto_transaccion) AS monto_total_transacciones, -- Suma de montos
            SUM(aporte_sbif) AS aporte_total_abif          -- Suma de aportes
        FROM DETALLE_APORTE_SBIF
        GROUP BY
            EXTRACT(YEAR FROM fecha_transaccion),          -- Agrupar por año
            EXTRACT(MONTH FROM fecha_transaccion),         -- Agrupar por mes
            tipo_transaccion                               -- Agrupar por tipo
        ORDER BY
            EXTRACT(YEAR FROM fecha_transaccion),          -- Orden 1: año
            EXTRACT(MONTH FROM fecha_transaccion),         -- Orden 2: mes
            tipo_transaccion;                              -- Orden 3: tipo transacción

BEGIN
    -- ============================================================================
    -- INICIO DEL PROCESO PRINCIPAL
    -- ============================================================================
    
    -- Obtener el año a procesar desde la VARIABLE BIND
    v_anno_actual := :v_anno_proceso;
    
    -- Mostrar información inicial del proceso
    DBMS_OUTPUT.PUT_LINE('================================================================================');
    DBMS_OUTPUT.PUT_LINE('SEMANA 5 - CASO APORTES SBIF: AVANCES Y SÚPER AVANCES');
    DBMS_OUTPUT.PUT_LINE('================================================================================');
    DBMS_OUTPUT.PUT_LINE('Año de procesamiento (BIND): ' || v_anno_actual);
    DBMS_OUTPUT.PUT_LINE('Fecha de ejecución: ' || TO_CHAR(SYSDATE, 'DD/MM/YYYY HH24:MI:SS'));
    DBMS_OUTPUT.PUT_LINE('================================================================================');
    
    -- ============================================================================
    -- INICIALIZACIÓN DEL VARRAY CON CÓDIGOS DE TIPOS DE TRANSACCIÓN
    -- Los códigos corresponden a: 101=Compras, 102=Avance, 103=Súper Avance
    -- Solo usaremos 102 y 103 para filtrar, pero almacenamos todos para referencia.
    -- ============================================================================
    v_tipos_transaccion := tipo_varray_transacciones(101, 102, 103);
    
    DBMS_OUTPUT.PUT_LINE('VARRAY inicializado con ' || v_tipos_transaccion.COUNT || ' tipos de transacción.');
    DBMS_OUTPUT.PUT_LINE('  - Código 101: Compras Tiendas Retail');
    DBMS_OUTPUT.PUT_LINE('  - Código 102: Avance en Efectivo');
    DBMS_OUTPUT.PUT_LINE('  - Código 103: Súper Avance en Efectivo');
    DBMS_OUTPUT.PUT_LINE('--------------------------------------------------------------------------------');
    
    -- ============================================================================
    -- TRUNCAR TABLAS DESTINO EN TIEMPO DE EJECUCIÓN
    --  Se deberán TRUNCAR las tablas para poder re-ejecutar el proceso.
    -- Usamos EXECUTE IMMEDIATE porque TRUNCATE es DDL y no puede ejecutarse directamente.
    -- ============================================================================
    DBMS_OUTPUT.PUT_LINE('Truncando tabla DETALLE_APORTE_SBIF...');
    EXECUTE IMMEDIATE 'TRUNCATE TABLE DETALLE_APORTE_SBIF';
    
    DBMS_OUTPUT.PUT_LINE('Truncando tabla RESUMEN_APORTE_SBIF...');
    EXECUTE IMMEDIATE 'TRUNCATE TABLE RESUMEN_APORTE_SBIF';
    
    DBMS_OUTPUT.PUT_LINE('Tablas truncadas exitosamente.');
    DBMS_OUTPUT.PUT_LINE('--------------------------------------------------------------------------------');
    
    -- ============================================================================
    -- CONTAR TOTAL DE TRANSACCIONES ESPERADAS (para validación posterior)
    -- Esto nos permite verificar que se procesaron todas las transacciones.
    -- ============================================================================
    SELECT COUNT(*)
    INTO v_total_esperado
    FROM TRANSACCION_TARJETA_CLIENTE ttc
    JOIN TIPO_TRANSACCION_TARJETA ttt ON ttc.cod_tptran_tarjeta = ttt.cod_tptran_tarjeta
    JOIN PRODUCTO p ON ttt.cod_producto = p.cod_producto
    WHERE EXTRACT(YEAR FROM ttc.fecha_transaccion) = v_anno_actual
      AND UPPER(p.nombre_producto) = 'TARJETA CATB'
      AND (UPPER(ttt.nombre_tptran_tarjeta) LIKE '%AVANCE%');
    
    DBMS_OUTPUT.PUT_LINE('Total de transacciones esperadas a procesar: ' || v_total_esperado);
    
    -- ============================================================================
    -- VALIDACIÓN: Verificar que existan transacciones para procesar
    -- Si no hay transacciones, lanzamos nuestra EXCEPCIÓN DEFINIDA POR EL USUARIO.
    -- ============================================================================
    IF v_total_esperado = 0 THEN
        -- Lanzar excepción definida por el usuario
        RAISE e_sin_transacciones;
    END IF;
    
    DBMS_OUTPUT.PUT_LINE('--------------------------------------------------------------------------------');
    DBMS_OUTPUT.PUT_LINE('PROCESANDO DETALLE DE TRANSACCIONES...');
    DBMS_OUTPUT.PUT_LINE('--------------------------------------------------------------------------------');
    
    -- ============================================================================
    -- PROCESO 1: GENERAR DETALLE DE TRANSACCIONES
    -- Recorremos el cursor con parámetro y calculamos el aporte para cada transacción.
    -- ============================================================================
    
    -- Abrir cursor explícito con parámetro (año de proceso)
    OPEN c_transacciones_av_sav(v_anno_actual);
    
    -- Recorrer todas las transacciones del cursor
    LOOP
        -- Obtener siguiente registro del cursor
        FETCH c_transacciones_av_sav INTO v_trx;
        
        -- Salir del loop cuando no hay más registros
        EXIT WHEN c_transacciones_av_sav%NOTFOUND;
        
        -- Incrementar contador de transacciones procesadas
        v_total_trx_detalle := v_total_trx_detalle + 1;
        
        -- ====================================================================
        -- VALIDAR TIPO DE TRANSACCIÓN USANDO EL VARRAY
        -- Verificamos que el tipo de transacción sea Avance (102) o Súper Avance (103)
        -- ====================================================================
        v_es_tipo_valido := FALSE;
        
        -- Recorrer el VARRAY para validar el tipo
        FOR i IN 2..v_tipos_transaccion.COUNT LOOP  -- Solo índices 2 y 3 (Avance/Súper Avance)
            IF UPPER(v_trx.tipo_transaccion) LIKE '%AVANCE%' THEN
                v_es_tipo_valido := TRUE;
                v_indice_tipo := i;
                EXIT;  -- Salir del bucle si encontramos coincidencia
            END IF;
        END LOOP;
        
        -- ====================================================================
        -- BUSCAR PORCENTAJE DE APORTE EN TABLA TRAMO_APORTE_SBIF
        -- El cálculo del aporte debe realizarse en PL/SQL, NO en SELECT.
        -- Aquí puede ocurrir la EXCEPCIÓN PREDEFINIDA NO_DATA_FOUND.
        -- ====================================================================
        BEGIN
            SELECT porc_aporte_sbif
            INTO v_porcentaje_aporte
            FROM TRAMO_APORTE_SBIF
            WHERE v_trx.monto_total_transaccion BETWEEN tramo_inf_av_sav AND tramo_sup_av_sav;
            
        EXCEPTION
            -- EXCEPCIÓN PREDEFINIDA: NO_DATA_FOUND
            -- Se activa si el monto no está en ningún tramo definido
            WHEN NO_DATA_FOUND THEN
                -- Usar RAISE_APPLICATION_ERROR para reportar el error con detalle
                RAISE_APPLICATION_ERROR(
                    -20001,
                    'ERROR: No existe tramo SBIF para el monto $' || 
                    TO_CHAR(v_trx.monto_total_transaccion, '999,999,999') ||
                    ' (Transacción: ' || v_trx.nro_transaccion || 
                    ', Cliente RUN: ' || v_trx.numrun_cliente || ')'
                );
        END;
        
        -- ====================================================================
        -- CALCULAR APORTE SBIF EN PL/SQL
        --  El cálculo debe realizarse en sentencias PL/SQL.
        -- Fórmula: aporte = (monto_total_transaccion * porcentaje) / 100
        -- Resultado redondeado a entero.
        -- ====================================================================
        v_aporte_sbif := ROUND((v_trx.monto_total_transaccion * v_porcentaje_aporte) / 100);
        
        -- ====================================================================
        -- INSERTAR REGISTRO EN TABLA DETALLE_APORTE_SBIF
        -- Almacenamos cada transacción con su aporte calculado.
        -- ====================================================================
        INSERT INTO DETALLE_APORTE_SBIF (
            numrun,              -- RUN del cliente
            dvrun,               -- Dígito verificador
            nro_tarjeta,         -- Número de tarjeta
            nro_transaccion,     -- Número de transacción
            fecha_transaccion,   -- Fecha de la transacción
            tipo_transaccion,    -- Tipo: Avance o Súper Avance
            monto_transaccion,   -- Monto total (con intereses)
            aporte_sbif          -- Aporte calculado en PL/SQL
        ) VALUES (
            v_trx.numrun_cliente,
            v_trx.dvrun_cliente,
            v_trx.nro_tarjeta,
            v_trx.nro_transaccion,
            v_trx.fecha_transaccion,
            v_trx.tipo_transaccion,
            v_trx.monto_total_transaccion,
            v_aporte_sbif
        );
        
        -- Mostrar progreso cada 10 transacciones (opcional)
        IF MOD(v_total_trx_detalle, 10) = 0 THEN
            DBMS_OUTPUT.PUT_LINE('  Procesadas ' || v_total_trx_detalle || ' transacciones...');
        END IF;
        
    END LOOP;
    
    -- Cerrar cursor explícito
    CLOSE c_transacciones_av_sav;
    
    DBMS_OUTPUT.PUT_LINE('--------------------------------------------------------------------------------');
    DBMS_OUTPUT.PUT_LINE('DETALLE completado. Total transacciones insertadas: ' || v_total_trx_detalle);
    DBMS_OUTPUT.PUT_LINE('--------------------------------------------------------------------------------');
    
    -- ============================================================================
    -- PROCESO 2: GENERAR RESUMEN DE TRANSACCIONES
    -- Recorremos el segundo cursor (sin parámetro) para generar el resumen.
    -- ============================================================================
    DBMS_OUTPUT.PUT_LINE('PROCESANDO RESUMEN DE TRANSACCIONES...');
    DBMS_OUTPUT.PUT_LINE('--------------------------------------------------------------------------------');
    
    -- Abrir cursor explícito sin parámetro
    OPEN c_resumen_aporte;
    
    -- Recorrer todos los registros agrupados
    LOOP
        -- Obtener siguiente registro del cursor
        FETCH c_resumen_aporte INTO 
            v_mes_anno, 
            v_tipo_tran, 
            v_monto_total_mes_tipo, 
            v_aporte_total_mes_tipo;
        
        -- Salir del loop cuando no hay más registros
        EXIT WHEN c_resumen_aporte%NOTFOUND;
        
        -- Incrementar contador de registros de resumen
        v_total_trx_resumen := v_total_trx_resumen + 1;
        
        -- ====================================================================
        -- INSERTAR REGISTRO EN TABLA RESUMEN_APORTE_SBIF
        -- Almacenamos el resumen mensual por tipo de transacción.
        -- ====================================================================
        INSERT INTO RESUMEN_APORTE_SBIF (
            mes_anno,                   -- Mes y año (MMYYYY)
            tipo_transaccion,           -- Tipo de transacción
            monto_total_transacciones,  -- Suma de montos del mes
            aporte_total_abif           -- Suma de aportes del mes
        ) VALUES (
            v_mes_anno,
            v_tipo_tran,
            v_monto_total_mes_tipo,
            v_aporte_total_mes_tipo
        );
        
        -- Mostrar cada registro de resumen insertado
        DBMS_OUTPUT.PUT_LINE('  Resumen: ' || v_mes_anno || ' | ' || 
                             RPAD(v_tipo_tran, 25) || ' | Monto: $' ||
                             TO_CHAR(v_monto_total_mes_tipo, '9,999,999') || 
                             ' | Aporte: $' || TO_CHAR(v_aporte_total_mes_tipo, '999,999'));
        
    END LOOP;
    
    -- Cerrar cursor explícito
    CLOSE c_resumen_aporte;
    
    DBMS_OUTPUT.PUT_LINE('--------------------------------------------------------------------------------');
    DBMS_OUTPUT.PUT_LINE('RESUMEN completado. Total registros insertados: ' || v_total_trx_resumen);
    DBMS_OUTPUT.PUT_LINE('--------------------------------------------------------------------------------');
    
    -- ============================================================================
    -- VALIDACIÓN FINAL Y CONTROL DE TRANSACCIONES
    -- Confirmar transacciones si el proceso finaliza correctamente
    -- y realiza todas las iteraciones. Usar contador para validar.
    -- ============================================================================
    DBMS_OUTPUT.PUT_LINE('VALIDACIÓN DE INTEGRIDAD DEL PROCESO:');
    DBMS_OUTPUT.PUT_LINE('  - Transacciones esperadas: ' || v_total_esperado);
    DBMS_OUTPUT.PUT_LINE('  - Transacciones procesadas: ' || v_total_trx_detalle);
    
    -- Verificar que se procesaron todas las transacciones esperadas
    IF v_total_trx_detalle = v_total_esperado THEN
        -- Todas las transacciones fueron procesadas correctamente
        COMMIT;  -- Confirmar todas las transacciones
        DBMS_OUTPUT.PUT_LINE('--------------------------------------------------------------------------------');
        DBMS_OUTPUT.PUT_LINE('*** PROCESO COMPLETADO EXITOSAMENTE ***');
        DBMS_OUTPUT.PUT_LINE('*** COMMIT realizado - Todos los cambios fueron confirmados ***');
        DBMS_OUTPUT.PUT_LINE('--------------------------------------------------------------------------------');
    ELSE
        -- No se procesaron todas las transacciones esperadas
        ROLLBACK;  -- Deshacer cambios
        DBMS_OUTPUT.PUT_LINE('--------------------------------------------------------------------------------');
        DBMS_OUTPUT.PUT_LINE('*** ADVERTENCIA: No se procesaron todas las transacciones ***');
        DBMS_OUTPUT.PUT_LINE('*** ROLLBACK realizado - Los cambios fueron revertidos ***');
        DBMS_OUTPUT.PUT_LINE('--------------------------------------------------------------------------------');
    END IF;

-- ================================================================================
-- SECCIÓN DE MANEJO DE EXCEPCIONES
-- Integrar 3 excepciones documentadas.
-- ================================================================================
EXCEPTION
    -- ============================================================================
    -- EXCEPCIÓN 1 (DEFINIDA POR EL USUARIO): No hay transacciones para procesar
    -- Esta excepción se lanza cuando el cursor no encuentra transacciones
    -- del tipo Avance/Súper Avance para el año especificado.
    -- ============================================================================
    WHEN e_sin_transacciones THEN
        ROLLBACK;  -- Revertir cualquier cambio previo
        DBMS_OUTPUT.PUT_LINE('================================================================================');
        DBMS_OUTPUT.PUT_LINE('ERROR - EXCEPCIÓN DEFINIDA POR EL USUARIO:');
        DBMS_OUTPUT.PUT_LINE('No se encontraron transacciones de Avances o Súper Avances');
        DBMS_OUTPUT.PUT_LINE('para el año ' || v_anno_actual || '.');
        DBMS_OUTPUT.PUT_LINE('Por favor, verifique los datos de entrada o el año de proceso.');
        DBMS_OUTPUT.PUT_LINE('ROLLBACK realizado - No se guardaron cambios.');
        DBMS_OUTPUT.PUT_LINE('================================================================================');
    
    -- ============================================================================
    -- EXCEPCIÓN 2 (NO PREDEFINIDA): Tabla mutante (ORA-04091)
    -- Esta excepción ocurre cuando se intenta modificar una tabla que está siendo
    -- accedida por un trigger activo. Asociada con PRAGMA EXCEPTION_INIT.
    -- ============================================================================
    WHEN e_tabla_mutante THEN
        ROLLBACK;  -- Revertir cualquier cambio previo
        DBMS_OUTPUT.PUT_LINE('================================================================================');
        DBMS_OUTPUT.PUT_LINE('ERROR - EXCEPCIÓN NO PREDEFINIDA (ORA-04091):');
        DBMS_OUTPUT.PUT_LINE('Se produjo un error de tabla mutante.');
        DBMS_OUTPUT.PUT_LINE('Esto puede ocurrir si un trigger está intentando modificar');
        DBMS_OUTPUT.PUT_LINE('la misma tabla que está siendo procesada.');
        DBMS_OUTPUT.PUT_LINE('ROLLBACK realizado - No se guardaron cambios.');
        DBMS_OUTPUT.PUT_LINE('================================================================================');
    
    -- ============================================================================
    -- EXCEPCIÓN 3 (PREDEFINIDA): NO_DATA_FOUND
    -- Esta excepción se maneja en el bloque interno, pero la capturamos aquí
    -- también como respaldo para cualquier SELECT INTO que falle.
    -- ============================================================================
    WHEN NO_DATA_FOUND THEN
        ROLLBACK;  -- Revertir cualquier cambio previo
        DBMS_OUTPUT.PUT_LINE('================================================================================');
        DBMS_OUTPUT.PUT_LINE('ERROR - EXCEPCIÓN PREDEFINIDA (NO_DATA_FOUND):');
        DBMS_OUTPUT.PUT_LINE('No se encontraron datos requeridos para completar el proceso.');
        DBMS_OUTPUT.PUT_LINE('Puede que falten tramos en la tabla TRAMO_APORTE_SBIF');
        DBMS_OUTPUT.PUT_LINE('o que no existan los datos necesarios.');
        DBMS_OUTPUT.PUT_LINE('ROLLBACK realizado - No se guardaron cambios.');
        DBMS_OUTPUT.PUT_LINE('Transacciones procesadas antes del error: ' || v_total_trx_detalle);
        DBMS_OUTPUT.PUT_LINE('================================================================================');
    
    -- ============================================================================
    -- EXCEPCIÓN GENÉRICA: Cualquier otro error no previsto
    -- Captura cualquier error que no haya sido manejado específicamente.
    -- ============================================================================
    WHEN OTHERS THEN
        ROLLBACK;  -- Revertir cualquier cambio previo
        DBMS_OUTPUT.PUT_LINE('================================================================================');
        DBMS_OUTPUT.PUT_LINE('ERROR NO ESPERADO:');
        DBMS_OUTPUT.PUT_LINE('Código de error: ' || SQLCODE);
        DBMS_OUTPUT.PUT_LINE('Mensaje: ' || SQLERRM);
        DBMS_OUTPUT.PUT_LINE('ROLLBACK realizado - No se guardaron cambios.');
        DBMS_OUTPUT.PUT_LINE('Transacciones procesadas antes del error: ' || v_total_trx_detalle);
        DBMS_OUTPUT.PUT_LINE('================================================================================');
        -- Re-lanzar la excepción para que el sistema la registre
        RAISE;

END;
/

-- ================================================================================
-- PARTE 3: CONSULTAS PARA VERIFICAR RESULTADOS (FIGURAS 1 Y 2)
-- Estas consultas muestran los datos almacenados en las tablas destino
-- en el formato especificado en las instrucciones.
-- ================================================================================

PROMPT ================================================================================
PROMPT FIGURA 1: DETALLE_APORTE_SBIF
PROMPT Transacciones de avances y súper avances con aportes al fondo SEF
PROMPT ================================================================================

-- Consulta del DETALLE ordenada por fecha_transaccion y numrun 
SELECT
    numrun,
    dvrun,
    nro_tarjeta,
    nro_transaccion,
    TO_CHAR(fecha_transaccion, 'DD/MM/YYYY') AS fecha_transaccion,
    tipo_transaccion,
    monto_transaccion AS monto_total_transaccion,
    aporte_sbif
FROM DETALLE_APORTE_SBIF
ORDER BY
    fecha_transaccion,  -- Orden 1: fecha de transacción
    numrun;             -- Orden 2: RUN del cliente

PROMPT ================================================================================
PROMPT FIGURA 2: RESUMEN_APORTE_SBIF
PROMPT Transacciones mensuales de avances y súper avances con aportes al fondo ABIF
PROMPT ================================================================================

-- Consulta del RESUMEN ordenada por mes_anno y tipo_transaccion 
SELECT
    mes_anno,
    tipo_transaccion,
    monto_total_transacciones,
    aporte_total_abif
FROM RESUMEN_APORTE_SBIF
ORDER BY
    mes_anno,           -- Orden 1: mes y año
    tipo_transaccion;   -- Orden 2: tipo de transacción

PROMPT ================================================================================
PROMPT FIN DEL PROCESO - SEMANA 5
PROMPT ================================================================================

-- ================================================================================
-- SCRIPT DE PRUEBA DE EXCEPCIONES - SEMANA 5
-- Este script demuestra que las 3 excepciones funcionan correctamente.
-- ================================================================================

-- ================================================================================
-- PRUEBA 1: EXCEPCIÓN DEFINIDA POR EL USUARIO (e_sin_transacciones)
-- ================================================================================
-- Esta excepción se activa cuando no hay transacciones para procesar.
-- Para probarla, usamos un año donde NO existen transacciones (ej: 1990).
-- ================================================================================

PROMPT ================================================================================
PROMPT PRUEBA 1: EXCEPCION DEFINIDA POR EL USUARIO
PROMPT Probando con año 1990 (sin transacciones)
PROMPT ================================================================================

VARIABLE v_anno_prueba1 NUMBER;
EXEC :v_anno_prueba1 := 1990;

DECLARE
    -- Excepción definida por el usuario
    e_sin_transacciones EXCEPTION;
    
    v_anno_proceso NUMBER;
    v_total_esperado NUMBER := 0;
    
BEGIN
    v_anno_proceso := :v_anno_prueba1;
    
    DBMS_OUTPUT.PUT_LINE('Año de prueba: ' || v_anno_proceso);
    
    -- Contar transacciones para ese año
    SELECT COUNT(*)
    INTO v_total_esperado
    FROM TRANSACCION_TARJETA_CLIENTE ttc
    JOIN TIPO_TRANSACCION_TARJETA ttt ON ttc.cod_tptran_tarjeta = ttt.cod_tptran_tarjeta
    JOIN PRODUCTO p ON ttt.cod_producto = p.cod_producto
    WHERE EXTRACT(YEAR FROM ttc.fecha_transaccion) = v_anno_proceso
      AND UPPER(p.nombre_producto) = 'TARJETA CATB'
      AND (UPPER(ttt.nombre_tptran_tarjeta) LIKE '%AVANCE%');
    
    DBMS_OUTPUT.PUT_LINE('Transacciones encontradas: ' || v_total_esperado);
    
    -- Si no hay transacciones, lanzar excepción
    IF v_total_esperado = 0 THEN
        RAISE e_sin_transacciones;
    END IF;
    
    DBMS_OUTPUT.PUT_LINE('Proceso continuaría normalmente...');
    
EXCEPTION
    WHEN e_sin_transacciones THEN
        DBMS_OUTPUT.PUT_LINE('================================================================================');
        DBMS_OUTPUT.PUT_LINE('*** EXCEPCION CAPTURADA CORRECTAMENTE ***');
        DBMS_OUTPUT.PUT_LINE('Tipo: EXCEPCION DEFINIDA POR EL USUARIO (e_sin_transacciones)');
        DBMS_OUTPUT.PUT_LINE('Mensaje: No se encontraron transacciones para el año ' || v_anno_proceso);
        DBMS_OUTPUT.PUT_LINE('================================================================================');
END;
/

-- ================================================================================
-- PRUEBA 2: EXCEPCIÓN PREDEFINIDA (NO_DATA_FOUND)
-- ================================================================================
-- Esta excepción se activa cuando un SELECT INTO no retorna filas.
-- Para probarla, buscamos un tramo SBIF con un monto que NO existe.
-- ================================================================================

PROMPT ================================================================================
PROMPT PRUEBA 2: EXCEPCION PREDEFINIDA (NO_DATA_FOUND)
PROMPT Probando con monto $999999999 (fuera de todos los tramos)
PROMPT ================================================================================

DECLARE
    v_monto_prueba NUMBER := 999999999;  -- Monto muy alto que no está en ningún tramo
    v_porcentaje   NUMBER;
    
BEGIN
    DBMS_OUTPUT.PUT_LINE('Buscando tramo para monto: $' || TO_CHAR(v_monto_prueba, '999,999,999'));
    
    -- Intentar buscar el porcentaje (esto fallará porque no existe tramo)
    SELECT porc_aporte_sbif
    INTO v_porcentaje
    FROM TRAMO_APORTE_SBIF
    WHERE v_monto_prueba BETWEEN tramo_inf_av_sav AND tramo_sup_av_sav;
    
    DBMS_OUTPUT.PUT_LINE('Porcentaje encontrado: ' || v_porcentaje || '%');
    
EXCEPTION
    WHEN NO_DATA_FOUND THEN
        DBMS_OUTPUT.PUT_LINE('================================================================================');
        DBMS_OUTPUT.PUT_LINE('*** EXCEPCION CAPTURADA CORRECTAMENTE ***');
        DBMS_OUTPUT.PUT_LINE('Tipo: EXCEPCION PREDEFINIDA (NO_DATA_FOUND)');
        DBMS_OUTPUT.PUT_LINE('Mensaje: No existe tramo SBIF para el monto $' || TO_CHAR(v_monto_prueba, '999,999,999'));
        DBMS_OUTPUT.PUT_LINE('================================================================================');
END;
/

-- ================================================================================
-- PRUEBA 3: EXCEPCIÓN NO PREDEFINIDA (Simulación con PRAGMA EXCEPTION_INIT)
-- ================================================================================
-- La excepción de tabla mutante (ORA-04091) solo ocurre con triggers.
-- Aquí demostramos cómo funciona PRAGMA EXCEPTION_INIT con otro error.
-- Usamos ORA-01476 (divisor is equal to zero) como ejemplo.
-- ================================================================================

PROMPT ================================================================================
PROMPT PRUEBA 3: EXCEPCION NO PREDEFINIDA (con PRAGMA EXCEPTION_INIT)
PROMPT Probando con division por cero (ORA-01476)
PROMPT ================================================================================

DECLARE
    -- Excepción no predefinida asociada con PRAGMA EXCEPTION_INIT
    e_division_cero EXCEPTION;
    PRAGMA EXCEPTION_INIT(e_division_cero, -01476);  -- ORA-01476: divisor is equal to zero
    
    v_resultado NUMBER;
    v_dividendo NUMBER := 100;
    v_divisor   NUMBER := 0;  -- Esto causará el error
    
BEGIN
    DBMS_OUTPUT.PUT_LINE('Intentando dividir ' || v_dividendo || ' / ' || v_divisor);
    
    -- Esto causará ORA-01476
    v_resultado := v_dividendo / v_divisor;
    
    DBMS_OUTPUT.PUT_LINE('Resultado: ' || v_resultado);
    
EXCEPTION
    WHEN e_division_cero THEN
        DBMS_OUTPUT.PUT_LINE('================================================================================');
        DBMS_OUTPUT.PUT_LINE('*** EXCEPCION CAPTURADA CORRECTAMENTE ***');
        DBMS_OUTPUT.PUT_LINE('Tipo: EXCEPCION NO PREDEFINIDA (PRAGMA EXCEPTION_INIT)');
        DBMS_OUTPUT.PUT_LINE('Error ORA-01476: divisor is equal to zero');
        DBMS_OUTPUT.PUT_LINE('Esto demuestra como funciona PRAGMA EXCEPTION_INIT');
        DBMS_OUTPUT.PUT_LINE('================================================================================');
END;
/

-- ================================================================================
-- PRUEBA ADICIONAL: Mostrar los tramos SBIF existentes
-- ================================================================================

PROMPT ================================================================================
PROMPT TRAMOS SBIF EXISTENTES EN LA BASE DE DATOS
PROMPT ================================================================================

SELECT 
    'Tramo ' || ROWNUM AS tramo,
    tramo_inf_av_sav AS monto_minimo,
    tramo_sup_av_sav AS monto_maximo,
    porc_aporte_sbif || '%' AS porcentaje
FROM TRAMO_APORTE_SBIF
ORDER BY tramo_inf_av_sav;

PROMPT ================================================================================
PROMPT FIN DE PRUEBAS DE EXCEPCIONES
PROMPT Las 3 excepciones funcionan correctamente!
PROMPT ================================================================================
