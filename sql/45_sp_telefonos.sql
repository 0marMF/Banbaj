USE [BNABAJ_486];   -- base del 486 (si la instalas con otro nombre, cámbialo aquí)
GO
/* =====================================================================
   Banbaj · 45 Teléfonos para CYBER (telbnx.prg + act_phone.prg)
   ---------------------------------------------------------------------
   ops.sp_telefonos arma, solo en la asignación, todos los teléfonos del DAT
   en el formato que acepta CYBER (formato actual, "2019"):
     celular  AREA 044 (lada 55/56) o 045 (resto) + 10 dígitos, TIPOTEL 5
     fijo     AREA 01 + lada (2 o 3 dígitos) + 8 o 7 dígitos, TIPOTEL 1 (TEL1),
              2 (TEL2) o 4 (resto)
   solo van los que tienen AREA + longitud en cfg.PHNVAL (las ladas que admite
   el cargador; copia mensual de PHNVAL de CYBER, sql/47_sp_ladas.sql).
   Con TEL_DEPURACION = ACTUAL se mandan completos (sub_mst.TXT, CUENTA|AREA|TELEFONO|TIPOTEL) y el
   procedimiento de CYBER (RCVRY.JSP_TEL_REMESA_486_BANBAJ) purga y agrega. Con DIFERENCIA se
   comparan aquí contra una foto de PHONE y a CYBER solo sube lo que cambia (ops.sp_tel_depura_calcular).

   Reglas de telbnx.prg (validadas contra TELSAN real: mismas 15,353 líneas):
   1. TEL1..TEL16 de cada cuenta; se quitan  espacio - / % # $ & @ \ *
      y se toman los últimos 10 caracteres.
   2. Se descartan: menos de 10 dígitos, con letras, los que empiezan con 0
      (telbnx los borra al final porque el área queda '010…') y los de
      TEL_INVALIDOS (1000000000, 9999999999, 0999999999 y, como en
      G4_025_TELEFONOS, 1111111111, 4444444444, 5555555555, 5000000000).
   3. Un teléfono por cuenta (gana el primero de TEL1..TEL16).
   4. Exclusiones de cfg.EXCLUSION (TIPO TELEFONO): con VALOR2 = cuenta (TELBAJ,
      quejas) o sin VALOR2 (lista negra, teléfonos de dueños del banco), y las
      quejas vigentes de CYBER (cfg.TEL_QUEJA_CYBER, ver sp_telefonos_refrescar_cyber).
   5. Lada: 2 dígitos si empieza con LADAS_2_DIGITOS (33, 55, 56, 81), si no 3.
      Celular si cae en un rango MOVIL de cfg.PLAN_NUMERACION (lada, serie, número).
      El que no está en ningún rango del plan sale como fijo con lada 01 (TEL_EXIGIR_PNM = 0, de fábrica,
      como telbnx.prg: así lo manda Fox y sube a CYBER). Con TEL_EXIGIR_PNM = 1 (como G4_025_TELEFONOS)
      se descarta y va al gescar de teléfono erróneo.
   ===================================================================== */
SET NOCOUNT ON;
GO

CREATE OR ALTER PROCEDURE ops.sp_telefonos
    @id_corrida INT
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @cliente VARCHAR(10) = (SELECT CLIENTE FROM ops.CORRIDA WHERE ID_CORRIDA = @id_corrida);
    DECLARE @lada2 TABLE (LADA VARCHAR(3) PRIMARY KEY);
    DECLARE @lada044 TABLE (LADA VARCHAR(3) PRIMARY KEY);
    INSERT INTO @lada2 SELECT DISTINCT LTRIM(RTRIM(value)) FROM STRING_SPLIT(ISNULL(cfg.fn_param(@cliente, 'LADAS_2_DIGITOS'), '33,55,56,81'), ',') WHERE LTRIM(RTRIM(value)) <> '';
    INSERT INTO @lada044 SELECT DISTINCT LTRIM(RTRIM(value)) FROM STRING_SPLIT(ISNULL(cfg.fn_param(@cliente, 'LADAS_044'), '55,56'), ',') WHERE LTRIM(RTRIM(value)) <> '';
    DECLARE @leidos INT, @invalidos INT, @repetidos INT, @quejas INT, @lista_negra INT, @n INT, @msg NVARCHAR(1000);

    /* 1. Un renglón por teléfono capturado */
    SELECT d.CUENTA2, v.N,
           RIGHT(REPLACE(REPLACE(REPLACE(REPLACE(REPLACE(REPLACE(REPLACE(REPLACE(REPLACE(REPLACE(
                 LTRIM(RTRIM(v.TEL)), ' ', ''), '-', ''), '/', ''), '%', ''), '#', ''), '$', ''), '&', ''), '@', ''), '\', ''), '*', ''), 10) AS T
    INTO #t
    FROM dat.DAT_486 d
    CROSS APPLY (VALUES (1, d.TEL1), (2, d.TEL2), (3, d.TEL3), (4, d.TEL4), (5, d.TEL5), (6, d.TEL6), (7, d.TEL7), (8, d.TEL8),
                        (9, d.TEL9), (10, d.TEL10), (11, d.TEL11), (12, d.TEL12), (13, d.TEL13), (14, d.TEL14), (15, d.TEL15),
                        (16, d.TEL16)) v(N, TEL)
    WHERE d.CLIENTE = @cliente AND d.CUENTA2 IS NOT NULL AND NULLIF(LTRIM(RTRIM(v.TEL)), '') IS NOT NULL;
    SET @leidos = @@ROWCOUNT;

    /* 2. Validación (los erróneos se guardan para el gescar de teléfono erróneo) */
    CREATE TABLE #err (CUENTA2 VARCHAR(28), N INT, T VARCHAR(40), MOTIVO VARCHAR(30));
    DELETE FROM #t
    OUTPUT deleted.CUENTA2, deleted.N, deleted.T, 'FORMATO' INTO #err
    WHERE LEN(T) < 10 OR T LIKE '%[^0-9]%' OR T LIKE '0%'
       OR T IN (SELECT LTRIM(RTRIM(value)) FROM STRING_SPLIT(ISNULL(cfg.fn_param(@cliente, 'TEL_INVALIDOS'), '1000000000,9999999999,0999999999'), ','));
    SET @invalidos = @@ROWCOUNT;

    /* Lista negra y teléfonos del banco (sin cuenta) */
    DELETE t FROM #t t
    WHERE EXISTS (SELECT 1 FROM cfg.EXCLUSION e WHERE e.CLIENTE = @cliente AND e.TIPO = 'TELEFONO' AND e.ACTIVO = 1
                    AND e.VALOR = t.T AND e.VALOR2 IS NULL);
    SET @lista_negra = @@ROWCOUNT;

    /* 3. Uno por cuenta: gana el primero de TEL1..TEL16 */
    ;WITH r AS (SELECT ROW_NUMBER() OVER (PARTITION BY CUENTA2, T ORDER BY N) AS RN FROM #t)
    DELETE FROM r WHERE RN > 1;
    SET @repetidos = @@ROWCOUNT;

    /* 4. Quejas (TELBAJ): teléfono dado de baja para esa cuenta */
    DELETE t FROM #t t
    WHERE EXISTS (SELECT 1 FROM cfg.EXCLUSION e WHERE e.CLIENTE = @cliente AND e.TIPO = 'TELEFONO' AND e.ACTIVO = 1
                    AND e.VALOR = t.T AND e.VALOR2 = t.CUENTA2)
       OR EXISTS (SELECT 1 FROM cfg.TEL_QUEJA_CYBER q WHERE q.CUENTA = t.CUENTA2 AND q.TELEFONO = t.T);
    SET @quejas = @@ROWCOUNT;

    /* 5. Lada, serie y número para clasificar fijo / celular con el plan de numeración */
    DECLARE @hay_pnm BIT = CASE WHEN EXISTS (SELECT 1 FROM cfg.PLAN_NUMERACION) THEN 1 ELSE 0 END,
            @exigir BIT = CASE WHEN ISNULL(cfg.fn_param(@cliente, 'TEL_EXIGIR_PNM'), '0') = '1' THEN 1 ELSE 0 END, @sin_pnm INT = 0;
    SELECT t.CUENTA2, t.N, t.T, l.LA2, p.TIPORED
    INTO #c
    FROM #t t
    CROSS APPLY (SELECT CASE WHEN EXISTS (SELECT 1 FROM @lada2 x WHERE x.LADA = LEFT(t.T, 2)) THEN LEFT(t.T, 2) ELSE LEFT(t.T, 3) END AS LA2) l
    CROSS APPLY (SELECT CASE WHEN LEN(l.LA2) = 2 THEN SUBSTRING(t.T, 3, 4) ELSE SUBSTRING(t.T, 4, 3) END AS SE2,
                        CAST(RIGHT(t.T, 4) AS INT) AS TE2) s
    OUTER APPLY (SELECT TOP (1) pn.TIPORED FROM cfg.PLAN_NUMERACION pn
                 WHERE pn.LADA = l.LA2 AND pn.SERIE = s.SE2 AND s.TE2 BETWEEN pn.N_INI AND pn.N_FIN
                 ORDER BY CASE WHEN pn.TIPORED = 'MOVIL' THEN 0 ELSE 1 END) p;

    IF @exigir = 1 AND @hay_pnm = 1
    BEGIN
        DELETE FROM #c OUTPUT deleted.CUENTA2, deleted.N, deleted.T, 'SIN PLAN DE NUMERACION' INTO #err
        WHERE TIPORED IS NULL;          -- 'NO CUMPLE CON PNM'
        SET @sin_pnm = @@ROWCOUNT;
    END;

    DELETE FROM ops.TELEFONO WHERE ID_CORRIDA = @id_corrida;

    INSERT INTO ops.TELEFONO (ID_CORRIDA, CUENTA2, AREA, TELEFONO, TIPOTEL, CAMPO_DAT)
    SELECT @id_corrida, c.CUENTA2,
           CASE WHEN c.TIPORED = 'MOVIL' THEN CASE WHEN EXISTS (SELECT 1 FROM @lada044 x WHERE x.LADA = c.LA2) THEN '044' ELSE '045' END
                ELSE '01' + c.LA2 END,
           CASE WHEN c.TIPORED = 'MOVIL' THEN c.T ELSE RIGHT(c.T, 10 - LEN(c.LA2)) END,
           CASE WHEN c.TIPORED = 'MOVIL' THEN '5' WHEN c.N = 1 THEN '1' WHEN c.N = 2 THEN '2' ELSE '4' END,
           CONCAT('TEL', c.N)
    FROM #c c;
    SET @n = @@ROWCOUNT;

    /* 6. Lada válida: solo lo que admite el cargador de CYBER, AREA + longitud en cfg.PHNVAL (copia mensual de PHNVAL) */
    DECLARE @sin_lada INT = 0;
    IF ISNULL(cfg.fn_param(@cliente, 'TEL_VALIDAR_LADA'), '1') = '1'
    BEGIN
        IF EXISTS (SELECT 1 FROM cfg.PHNVAL)
        BEGIN
            DELETE t
            OUTPUT deleted.CUENTA2, CAST(SUBSTRING(deleted.CAMPO_DAT, 4, 2) AS INT),
                   CONCAT(IIF(deleted.AREA LIKE '01%', SUBSTRING(deleted.AREA, 3, 3), ''), deleted.TELEFONO), 'LADA NO VALIDA' INTO #err
            FROM ops.TELEFONO t
            WHERE t.ID_CORRIDA = @id_corrida
              AND NOT EXISTS (SELECT 1 FROM cfg.PHNVAL p WHERE p.VTARECOD = t.AREA AND p.VTLENGTH = LEN(t.TELEFONO));
            SET @sin_lada = @@ROWCOUNT;
            SET @n -= @sin_lada;
        END
        ELSE
            EXEC ops.sp_log @id_corrida, 'TELEFONOS', 'AVISO', NULL, N'cfg.PHNVAL está vacía: no se pudo validar la lada (correr EXEC ops.sp_phnval_actualizar;).';
    END;

    IF NOT EXISTS (SELECT 1 FROM cfg.PLAN_NUMERACION)
        EXEC ops.sp_log @id_corrida, 'TELEFONOS', 'AVISO', NULL, N'cfg.PLAN_NUMERACION está vacío: no se puede exigir el plan y todos los teléfonos salen como fijos.';

    /* 7. Teléfonos erróneos nuevos (cuenta + teléfono que no se había visto): van en el gescar SCBACTH_TELERR.TXT.
       La primera vez que corre (no hay ninguno guardado) solo se registran los que ya había, sin gescar. */
    DECLARE @err_nuevos INT = 0, @err_inicial BIT = IIF(EXISTS (SELECT 1 FROM ops.TELEFONO_ERRONEO WHERE CLIENTE = @cliente AND ID_CORRIDA <> @id_corrida), 0, 1);
    DELETE FROM ops.TELEFONO_ERRONEO WHERE CLIENTE = @cliente AND ID_CORRIDA = @id_corrida;   -- si se repite la corrida
    IF ISNULL(cfg.fn_param(@cliente, 'GESCAR_TEL_ERRONEO'), '1') = '1'
    BEGIN
        /* Vacíos o solo ceros ("0", "0000000000"): la base no trae teléfono ahí, no es un teléfono erróneo */
        ;WITH e AS (SELECT CUENTA2, N, T, MOTIVO, ROW_NUMBER() OVER (PARTITION BY CUENTA2, T ORDER BY N) AS RN FROM #err
                    WHERE NULLIF(T, '') IS NOT NULL AND REPLACE(T, '0', '') <> '')
        INSERT INTO ops.TELEFONO_ERRONEO (CLIENTE, CUENTA2, TELEFONO, CAMPO_DAT, MOTIVO, ID_CORRIDA, GESCAR, SECU)
        SELECT @cliente, e.CUENTA2, e.T, CONCAT('TEL', e.N), e.MOTIVO, @id_corrida, IIF(@err_inicial = 1, 0, 1),
               ROW_NUMBER() OVER (PARTITION BY e.CUENTA2 ORDER BY e.N) - 1
        FROM e
        WHERE e.RN = 1
          AND NOT EXISTS (SELECT 1 FROM ops.TELEFONO_ERRONEO x WHERE x.CLIENTE = @cliente AND x.CUENTA2 = e.CUENTA2 AND x.TELEFONO = e.T);
        SET @err_nuevos = @@ROWCOUNT;
        IF @err_inicial = 1 AND @err_nuevos > 0
        BEGIN
            SET @msg = CONCAT(N'Primera vez del gescar de teléfono erróneo: ', @err_nuevos,
                              N' teléfonos erróneos que ya estaban en el DAT quedan registrados sin gescar; desde la siguiente asignación solo salen los nuevos.');
            EXEC ops.sp_log @id_corrida, 'TELEFONOS ERRONEOS', 'AVISO', @err_nuevos, @msg;
            SET @err_nuevos = 0;
        END;
    END;

    SET @msg = CONCAT(N'Capturados: ', @leidos, N' · inválidos: ', @invalidos, N' · lista negra/banco: ', @lista_negra,
                      N' · repetidos: ', @repetidos, N' · quejas (TELBAJ): ', @quejas, N' · sin plan de numeración: ', @sin_pnm, N' · lada no válida (PHNVAL): ', @sin_lada,
                      N' · erróneos nuevos (gescar): ', @err_nuevos, N' · a CYBER: ', @n, N' (celulares ', (SELECT COUNT(*) FROM ops.TELEFONO WHERE ID_CORRIDA = @id_corrida AND TIPOTEL = '5'), N')');
    EXEC ops.sp_log @id_corrida, 'TELEFONOS', 'OK', @n, @msg;

    /* Script para CYBER, después de cargar sub_mst.TXT en RCVRY.JSP_TAB_TEL_REMESA_486 (ACTUALIZA_PHONE.SQL).
       El procedimiento vive en CYBER y no se modifica desde aquí. */
    DELETE FROM ops.CYBER_SCRIPT WHERE ID_CORRIDA = @id_corrida AND SCRIPT IN ('TEL_BORRA', 'TEL_ACTUALIZA', 'TEL_DEPURA', 'TEL_ACTIVA_BANDERA', 'TEL_INACTIVA_BANDERA');
    /* borra.sql de ACT_PHONE: se vacía la remesa para volver a insertar */
    INSERT INTO ops.CYBER_SCRIPT (ID_CORRIDA, SCRIPT, NUM, SENTENCIA)
    VALUES (@id_corrida, 'TEL_BORRA', 1, N'TRUNCATE TABLE RCVRY.JSP_TAB_TEL_REMESA_486;');
    /* Renglón del día en RCVRY.JSP_VALIDADOR_TELEFONOS con el total que mandamos (antes lo insertaba FoxPro).
       JSP_TEL_REMESA_486_BANBAJ lo completa al final (diferencia contra lo cargado, activos, inactivos, nuevos). */
    IF ISNULL(cfg.fn_param(@cliente, 'CYBER_VALIDADOR_TELEFONOS'), '1') = '1'
        INSERT INTO ops.CYBER_SCRIPT (ID_CORRIDA, SCRIPT, NUM, SENTENCIA)
        VALUES (@id_corrida, 'TEL_BORRA', 2, CONCAT(N'INSERT INTO RCVRY.JSP_VALIDADOR_TELEFONOS (CLIENTE, FECHA, TOTAL_TELS) SELECT ''', @cliente, N''', SYSDATE, ', @n,
                N' FROM DUAL WHERE NOT EXISTS (SELECT 1 FROM RCVRY.JSP_VALIDADOR_TELEFONOS WHERE CLIENTE = ''', @cliente, N''' AND FIN IS NULL AND TRUNC(FECHA) = TRUNC(SYSDATE));'));
    INSERT INTO ops.CYBER_SCRIPT (ID_CORRIDA, SCRIPT, NUM, SENTENCIA)
    VALUES (@id_corrida, 'TEL_BORRA', 3, N'COMMIT;'),
           (@id_corrida, 'TEL_BORRA', 4, N'EXIT;');
    INSERT INTO ops.CYBER_SCRIPT (ID_CORRIDA, SCRIPT, NUM, SENTENCIA)
    VALUES (@id_corrida, 'TEL_ACTUALIZA', 1, CONCAT(N'EXECUTE ', ISNULL(cfg.fn_param(@cliente, 'CYBER_PROC_TELEFONOS'), N'RCVRY.JSP_TEL_REMESA_486_BANBAJ'), N';')),
           (@id_corrida, 'TEL_ACTUALIZA', 2, N'COMMIT;'),
           (@id_corrida, 'TEL_ACTUALIZA', 3, N'exit;');
    /* Bandera de CYBER: TEL_ACTIVA_BANDERA / TEL_INACTIVA_BANDERA */
    EXEC ops.sp_tel_bandera_script @id_corrida;
END;
GO

/* Bandera de CYBER para la depuración de teléfonos: la misma que los correos (CYBER_BANDERA_TELEFONOS, 416 de
   fábrica) en RCVRY.RPT_LOG_CYBER_REG y su bitácora RCVRY.RPT_LOG_CYBER. ops.sp_arribar_cyber la enciende antes de bajar
   la foto de PHONE y la apaga al terminar o si algo falla. */
CREATE OR ALTER PROCEDURE ops.sp_tel_bandera_script
    @id_corrida INT
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @cliente VARCHAR(10) = (SELECT CLIENTE FROM ops.CORRIDA WHERE ID_CORRIDA = @id_corrida);
    DELETE FROM ops.CYBER_SCRIPT WHERE ID_CORRIDA = @id_corrida AND SCRIPT IN ('TEL_ACTIVA_BANDERA', 'TEL_INACTIVA_BANDERA');
    DECLARE @bandera VARCHAR(10) = ISNULL(NULLIF(LTRIM(RTRIM(cfg.fn_param(@cliente, 'CYBER_BANDERA_TELEFONOS'))), N''), '416');
    IF @bandera LIKE '%[^0-9]%' THROW 50462, 'CYBER_BANDERA_TELEFONOS debe ser numérico (id_proc de RCVRY.RPT_LOG_CYBER_REG).', 1;
    INSERT INTO ops.CYBER_SCRIPT (ID_CORRIDA, SCRIPT, NUM, SENTENCIA)
    VALUES (@id_corrida, 'TEL_ACTIVA_BANDERA', 1, CONCAT(N'UPDATE RCVRY.RPT_LOG_CYBER_REG SET STATUS=1, ETAPA=''INICIA ACTUALIZACION PHONE 486'', ACTIVADO=SYSDATE  where id_proc=', @bandera, N';')),
           (@id_corrida, 'TEL_ACTIVA_BANDERA', 2, CONCAT(N'INSERT INTO RCVRY.rpt_log_cyber VALUES(', @bandera, N',1,SYSDATE,''PRODUCCION'',''ACTUALIZANDO PHONE G1 486'');')),
           (@id_corrida, 'TEL_ACTIVA_BANDERA', 3, N'COMMIT;'),
           (@id_corrida, 'TEL_ACTIVA_BANDERA', 4, N'EXIT'),
           (@id_corrida, 'TEL_INACTIVA_BANDERA', 1, CONCAT(N'INSERT INTO RCVRY.rpt_log_cyber VALUES(', @bandera, N',2,SYSDATE,''PRODUCCION'',''FINALIZA PROCESO ACTUALIZACION PHONE G1 486'');')),
           (@id_corrida, 'TEL_INACTIVA_BANDERA', 2, CONCAT(N'UPDATE RCVRY.RPT_LOG_CYBER_REG SET STATUS=0, ETAPA=''FINALIZA ACTUALIZACION PHONE G1 486'' where id_proc=', @bandera, N';')),
           (@id_corrida, 'TEL_INACTIVA_BANDERA', 3, N'COMMIT;'),
           (@id_corrida, 'TEL_INACTIVA_BANDERA', 4, N'EXIT');
END;
GO

/* =====================================================================
   ops.sp_asig_normalizar_telefonos (op9.prg "PEGADOS (PROGRAMA B)" + limpia.PRG)
   ---------------------------------------------------------------------
   Antes de dar de alta las cuentas (nuevas y reasignadas) en el DAT, sus
   TEL1..TEL16 se guardan normalizados como AREA + TELEFONO:
     fijo     '01' + lada + número (lada de 2 dígitos: TEL_DAT_LADAS_2 = 33, 55, 81)
     celular  TEL_DAT_AREA_MOVIL ('045') + 10 dígitos (plan de numeración)
   Los inválidos se borran. Solo quita espacios y guiones (como op9).
   Las cuentas que ya estaban en el DAT no pasan por aquí: en paso.prg se
   actualizan con los teléfonos tal como llegan y luego salen del layout.
   Nota: op9 usa ladas 33/55/81 y 045 para todos los celulares; telbnx usa
   33/55/56/81 y 044 para 55/56. Como telbnx vuelve a tomar los últimos 10
   dígitos, lo que llega a CYBER es lo mismo.
   ===================================================================== */
CREATE OR ALTER PROCEDURE ops.sp_asig_normalizar_telefonos
    @id_corrida INT
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @cliente VARCHAR(10) = (SELECT CLIENTE FROM ops.CORRIDA WHERE ID_CORRIDA = @id_corrida);
    DECLARE @movil VARCHAR(3) = ISNULL(cfg.fn_param(@cliente, 'TEL_DAT_AREA_MOVIL'), '045');
    DECLARE @lada2 TABLE (LADA VARCHAR(3) PRIMARY KEY);
    INSERT INTO @lada2 SELECT DISTINCT LTRIM(RTRIM(value)) FROM STRING_SPLIT(ISNULL(cfg.fn_param(@cliente, 'TEL_DAT_LADAS_2'), '33,55,81'), ',') WHERE LTRIM(RTRIM(value)) <> '';
    DECLARE @n INT, @validos INT, @msg NVARCHAR(400);

    SELECT l.RIESGO AS CUENTA, v.N, RIGHT(REPLACE(REPLACE(LTRIM(RTRIM(v.TEL)), ' ', ''), '-', ''), 10) AS T
    INTO #t
    FROM stg.LAYOUT_486 l
    CROSS APPLY (VALUES (1, l.TEL1), (2, l.TEL2), (3, l.TEL3), (4, l.TEL4), (5, l.TEL5), (6, l.TEL6), (7, l.TEL7), (8, l.TEL8),
                        (9, l.TEL9), (10, l.TEL10), (11, l.TEL11), (12, l.TEL12), (13, l.TEL13), (14, l.TEL14), (15, l.TEL15),
                        (16, l.TEL16)) v(N, TEL)
    WHERE l.ID_CORRIDA = @id_corrida AND l.ES_EXISTENTE = 0 AND NULLIF(LTRIM(RTRIM(v.TEL)), '') IS NOT NULL;
    SET @n = @@ROWCOUNT;

    SELECT t.CUENTA, t.N,
           CASE WHEN m.MOVIL = 1 THEN @movil + t.T ELSE '01' + l.LA2 + RIGHT(t.T, 10 - LEN(l.LA2)) END AS V
    INTO #v
    FROM #t t
    CROSS APPLY (SELECT CASE WHEN EXISTS (SELECT 1 FROM @lada2 x WHERE x.LADA = LEFT(t.T, 2)) THEN LEFT(t.T, 2) ELSE LEFT(t.T, 3) END AS LA2) l
    CROSS APPLY (SELECT CASE WHEN LEN(l.LA2) = 2 THEN SUBSTRING(t.T, 3, 4) ELSE SUBSTRING(t.T, 4, 3) END AS SE2,
                        TRY_CONVERT(INT, RIGHT(t.T, 4)) AS TE2) s
    CROSS APPLY (SELECT CASE WHEN EXISTS (SELECT 1 FROM cfg.PLAN_NUMERACION p
                                          WHERE p.LADA = l.LA2 AND p.SERIE = s.SE2 AND s.TE2 BETWEEN p.N_INI AND p.N_FIN
                                            AND p.TIPORED = 'MOVIL') THEN 1 ELSE 0 END AS MOVIL) m
    WHERE LEN(t.T) = 10 AND t.T NOT LIKE '%[^0-9]%' AND t.T NOT LIKE '00000%'
      AND t.T NOT IN (SELECT LTRIM(RTRIM(value)) FROM STRING_SPLIT(ISNULL(cfg.fn_param(@cliente, 'TEL_INVALIDOS'), '1000000000,9999999999,0999999999'), ','))
      AND TRY_CONVERT(BIGINT, t.T) > 0;
    SET @validos = @@ROWCOUNT;

    UPDATE l SET
        TEL1  = (SELECT V FROM #v v WHERE v.CUENTA = l.RIESGO AND v.N = 1),
        TEL2  = (SELECT V FROM #v v WHERE v.CUENTA = l.RIESGO AND v.N = 2),
        TEL3  = (SELECT V FROM #v v WHERE v.CUENTA = l.RIESGO AND v.N = 3),
        TEL4  = (SELECT V FROM #v v WHERE v.CUENTA = l.RIESGO AND v.N = 4),
        TEL5  = (SELECT V FROM #v v WHERE v.CUENTA = l.RIESGO AND v.N = 5),
        TEL6  = (SELECT V FROM #v v WHERE v.CUENTA = l.RIESGO AND v.N = 6),
        TEL7  = (SELECT V FROM #v v WHERE v.CUENTA = l.RIESGO AND v.N = 7),
        TEL8  = (SELECT V FROM #v v WHERE v.CUENTA = l.RIESGO AND v.N = 8),
        TEL9  = (SELECT V FROM #v v WHERE v.CUENTA = l.RIESGO AND v.N = 9),
        TEL10 = (SELECT V FROM #v v WHERE v.CUENTA = l.RIESGO AND v.N = 10),
        TEL11 = (SELECT V FROM #v v WHERE v.CUENTA = l.RIESGO AND v.N = 11),
        TEL12 = (SELECT V FROM #v v WHERE v.CUENTA = l.RIESGO AND v.N = 12),
        TEL13 = (SELECT V FROM #v v WHERE v.CUENTA = l.RIESGO AND v.N = 13),
        TEL14 = (SELECT V FROM #v v WHERE v.CUENTA = l.RIESGO AND v.N = 14),
        TEL15 = (SELECT V FROM #v v WHERE v.CUENTA = l.RIESGO AND v.N = 15),
        TEL16 = (SELECT V FROM #v v WHERE v.CUENTA = l.RIESGO AND v.N = 16)
    FROM stg.LAYOUT_486 l
    WHERE l.ID_CORRIDA = @id_corrida AND l.ES_EXISTENTE = 0;

    SET @msg = CONCAT(N'Teléfonos de cuentas nuevas y reasignadas: ', @n, N' · normalizados: ', @validos, N' · borrados por inválidos: ', @n - @validos);
    EXEC ops.sp_log @id_corrida, 'ASIG TELEFONOS DAT', 'OK', @validos, @msg;
END;
GO

/* Consulta de quejas que corre en el SQL Server de CYBER (mismas reglas que G4_025_TELEFONOS): cuenta y los
   últimos 10 dígitos de telo y telpho de cada tabla de TELBAJ_TABLAS, del grupo dado. Las tablas tienen distinta
   intercalación (Modern_Spanish_CI_AS y SQL_Latin1_General_CP1_CI_AS): cada columna se lleva a la misma
   (collate database_default) para que el union no falle. NULL = ninguna tabla válida (base.esquema.tabla).
   La usan ops.sp_telefonos_refrescar_cyber y ops.sp_diagnostico. */
CREATE OR ALTER FUNCTION ops.fn_telbaj_consulta (@tablas NVARCHAR(400), @grupo NVARCHAR(10))
RETURNS NVARCHAR(MAX)
AS
BEGIN
    RETURN (SELECT STRING_AGG(CAST(
                   N'select cuenta collate database_default as cuenta, right(rtrim(' + c.campo + N'), 10) collate database_default as tel from ' + LTRIM(RTRIM(t.value))
                 + N' where grupo = ''' + @grupo + N''' and cuenta <> '''' and len(cuenta) > 3 and left(cuenta, 1) not in (''X'', ''#'')'
                 + N' and len(rtrim(' + c.campo + N')) >= 10' AS NVARCHAR(MAX)), N' union ')
            FROM STRING_SPLIT(@tablas, N',') t
            CROSS JOIN (VALUES (N'telo'), (N'telpho')) c(campo)
            WHERE LTRIM(RTRIM(t.value)) LIKE N'[A-Za-z0-9_]%.[A-Za-z0-9_]%.[A-Za-z0-9_]%' AND LTRIM(RTRIM(t.value)) NOT LIKE N'%[^A-Za-z0-9_.]%'
              AND @grupo NOT LIKE N'%[^0-9]%');
END;
GO

/* =====================================================================
   ops.sp_telefonos_refrescar_cyber (como CYBER.dbo.G4_025_TELEFONOS)
   ---------------------------------------------------------------------
   Antes de armar los teléfonos de la asignación trae lo vigente de CYBER:
   1. Quejas: telbaj, telbaj1 y TENOVA1 del grupo (TELBAJ_GRUPO) por el
      servidor vinculado TELBAJ_LINKED_SERVER, con los últimos 10 dígitos de
      telo y telpho. Van a cfg.TEL_QUEJA_CYBER (se reemplaza completa).
   2. Plan de numeración: PNM_TABLA (de fábrica CYBER.dbo.CAT_PNM) reemplaza
      cfg.PLAN_NUMERACION. Si la tabla está en esta instancia se lee directo; si
      no, por PNM_LINKED_SERVER (de fábrica 192.168.50.51; vacío = el mismo de
      las quejas). Los vínculos los crea cfg.sp_telbaj_conectar.
   Si algo no está disponible o falla, deja aviso en la bitácora y se sigue con
   lo último que se cargó (o lo migrado). Corre fuera de transacción para que la
   consulta al servidor vinculado no pida transacción distribuida.
   ===================================================================== */
CREATE OR ALTER PROCEDURE ops.sp_telefonos_refrescar_cyber
    @id_corrida INT         = NULL,     -- NULL = a mano (instalación): los mensajes salen en pantalla, no en la bitácora
    @cliente_   VARCHAR(10) = '486'
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @cliente VARCHAR(10) = ISNULL((SELECT CLIENTE FROM ops.CORRIDA WHERE ID_CORRIDA = @id_corrida), @cliente_);
    DECLARE @srv SYSNAME = NULLIF(LTRIM(RTRIM(cfg.fn_param(@cliente, 'TELBAJ_LINKED_SERVER'))), N''),
            @grupo NVARCHAR(10) = ISNULL(cfg.fn_param(@cliente, 'TELBAJ_GRUPO'), N'1'),
            @tablas NVARCHAR(400) = ISNULL(cfg.fn_param(@cliente, 'TELBAJ_TABLAS'), N'cyber.dbo.telbaj,cyber.dbo.telbaj1,tenova.dbo.TENOVA1'),
            @pnm NVARCHAR(300) = NULLIF(LTRIM(RTRIM(cfg.fn_param(@cliente, 'PNM_TABLA'))), N''),
            @psrv SYSNAME,
            @q NVARCHAR(MAX), @sql NVARCHAR(MAX), @n INT, @msg NVARCHAR(4000);

    /* 1. Quejas */
    IF @srv IS NULL
        BEGIN IF @id_corrida IS NULL PRINT CONCAT(N'AVISO: ', N'Sin TELBAJ_LINKED_SERVER: se usan las quejas migradas y la última lectura.'); ELSE EXEC ops.sp_log @id_corrida, 'TELEFONOS CYBER', 'AVISO', NULL, N'Sin TELBAJ_LINKED_SERVER: se usan las quejas migradas y la última lectura.'; END;
    ELSE IF NOT EXISTS (SELECT 1 FROM sys.servers WHERE name = @srv)
    BEGIN
        SET @msg = CONCAT(N'No existe el servidor vinculado ', @srv, N' (créalo con EXEC cfg.sp_telbaj_conectar;): se usan las quejas migradas y la última lectura (', (SELECT COUNT(*) FROM cfg.TEL_QUEJA_CYBER), N').');
        BEGIN IF @id_corrida IS NULL PRINT CONCAT(N'AVISO: ', @msg); ELSE EXEC ops.sp_log @id_corrida, 'TELEFONOS CYBER', 'AVISO', NULL, @msg; END;
    END
    ELSE IF @grupo LIKE N'%[^0-9]%'
        THROW 50460, 'TELBAJ_GRUPO debe ser numérico.', 1;
    ELSE
    BEGIN
        /* Consulta que corre en el servidor remoto (ops.fn_telbaj_consulta, con la intercalación unificada) */
        SET @q = ops.fn_telbaj_consulta(@tablas, @grupo);
        IF @q IS NULL THROW 50461, 'TELBAJ_TABLAS no tiene tablas válidas (base.esquema.tabla).', 1;

        CREATE TABLE #q (CUENTA NVARCHAR(100) NULL, TEL NVARCHAR(100) NULL);
        SET @sql = N'INSERT INTO #q (CUENTA, TEL) SELECT cuenta, tel FROM OPENQUERY(' + QUOTENAME(@srv) + N', '''
                 + REPLACE(N'select distinct cuenta, tel from (' + @q + N') x', N'''', N'''''') + N''');';
        BEGIN TRY
            EXEC (@sql);
            BEGIN TRANSACTION;
            DELETE FROM cfg.TEL_QUEJA_CYBER;
            INSERT INTO cfg.TEL_QUEJA_CYBER (CUENTA, TELEFONO)
            SELECT DISTINCT LEFT(LTRIM(RTRIM(CUENTA)), 30), LTRIM(RTRIM(TEL)) FROM #q
            WHERE LEN(LTRIM(RTRIM(TEL))) = 10 AND LTRIM(RTRIM(TEL)) NOT LIKE N'%[^0-9]%' AND NULLIF(LTRIM(RTRIM(CUENTA)), N'') IS NOT NULL;
            SET @n = @@ROWCOUNT;
            COMMIT;
            SET @msg = CONCAT(N'Quejas leídas de CYBER (', @srv, N', grupo ', @grupo, N'): ', @n);
            BEGIN IF @id_corrida IS NULL PRINT CONCAT(N'OK: ', @msg); ELSE EXEC ops.sp_log @id_corrida, 'TELEFONOS CYBER', 'OK', @n, @msg; END;
        END TRY
        BEGIN CATCH
            IF @@TRANCOUNT > 0 ROLLBACK;
            SET @msg = CONCAT(N'No se pudieron leer las quejas de CYBER (se usa la última lectura): ', ERROR_MESSAGE());
            BEGIN IF @id_corrida IS NULL PRINT CONCAT(N'AVISO: ', @msg); ELSE EXEC ops.sp_log @id_corrida, 'TELEFONOS CYBER', 'AVISO', NULL, @msg; END;
        END CATCH;
    END;

    /* 2. Plan de numeración: en su propio servidor (PNM_LINKED_SERVER, de fábrica 192.168.50.51); vacío = el de las quejas */
    SET @psrv = ISNULL(NULLIF(LTRIM(RTRIM(cfg.fn_param(@cliente, 'PNM_LINKED_SERVER'))), N''), @srv);
    IF @pnm IS NOT NULL
    BEGIN
        DECLARE @pnm_sql NVARCHAR(MAX) = NULL, @pnm_de NVARCHAR(400) = @pnm;
        IF OBJECT_ID(@pnm) IS NOT NULL                -- en esta instancia
            SET @pnm_sql = N'INSERT INTO #p SELECT CAST(LADA AS NVARCHAR(50)), CAST(SERIE AS NVARCHAR(50)), CAST(NUMINI AS NVARCHAR(50)), CAST(NUMFIN AS NVARCHAR(50)), CAST(TIPORED AS NVARCHAR(50)) FROM '
                         + QUOTENAME(PARSENAME(@pnm, 3)) + N'.' + QUOTENAME(ISNULL(PARSENAME(@pnm, 2), N'dbo')) + N'.' + QUOTENAME(PARSENAME(@pnm, 1)) + N';';
        ELSE IF @psrv IS NOT NULL AND EXISTS (SELECT 1 FROM sys.servers WHERE name = @psrv)
                AND @pnm LIKE N'[A-Za-z0-9_]%.[A-Za-z0-9_]%.[A-Za-z0-9_]%' AND @pnm NOT LIKE N'%[^A-Za-z0-9_.]%'
            SELECT @pnm_sql = N'INSERT INTO #p SELECT LADA, SERIE, NUMINI, NUMFIN, TIPORED FROM OPENQUERY(' + QUOTENAME(@psrv)
                            + N', ''select cast(LADA as varchar(50)) as LADA, cast(SERIE as varchar(50)) as SERIE, cast(NUMINI as varchar(50)) as NUMINI,'
                            + N' cast(NUMFIN as varchar(50)) as NUMFIN, cast(TIPORED as varchar(50)) as TIPORED from ' + @pnm + N''');',
                   @pnm_de = CONCAT(@pnm, N' en ', @psrv);
        IF @pnm_sql IS NULL
        BEGIN
            SET @msg = CONCAT(N'No existe ', @pnm, N' en esta instancia ni el servidor vinculado ', ISNULL(@psrv, N'(sin PNM_LINKED_SERVER)'),
                              N' (créalo con EXEC cfg.sp_telbaj_conectar;): se usa el plan de numeración cargado (', (SELECT COUNT(*) FROM cfg.PLAN_NUMERACION), N' rangos).');
            BEGIN IF @id_corrida IS NULL PRINT CONCAT(N'AVISO: ', @msg); ELSE EXEC ops.sp_log @id_corrida, 'TELEFONOS CYBER', 'AVISO', NULL, @msg; END;
        END
        ELSE
        BEGIN
            CREATE TABLE #p (LADA NVARCHAR(50), SERIE NVARCHAR(50), N_INI NVARCHAR(50), N_FIN NVARCHAR(50), TIPORED NVARCHAR(50));
            SET @sql = @pnm_sql;
            BEGIN TRY
                EXEC (@sql);
                ;WITH x AS (
                    SELECT l.LADA, RIGHT(REPLICATE('0', 4) + LTRIM(RTRIM(SERIE)), CASE WHEN LEN(l.LADA) = 2 THEN 4 ELSE 3 END) AS SERIE, LTRIM(RTRIM(SERIE)) AS SERIE_ORIG,
                           TRY_CONVERT(INT, N_INI) AS N_INI, TRY_CONVERT(INT, N_FIN) AS N_FIN, UPPER(LTRIM(RTRIM(TIPORED))) AS TIPORED
                    FROM #p CROSS APPLY (SELECT LTRIM(RTRIM(LADA)) AS LADA) l),
                y AS (
                    SELECT LADA, SERIE, N_INI, N_FIN, TIPORED,
                           ROW_NUMBER() OVER (PARTITION BY LADA, SERIE, N_INI ORDER BY CASE WHEN TIPORED = 'MOVIL' THEN 0 ELSE 1 END) AS RN
                    FROM x
                    WHERE LEN(LADA) IN (2, 3) AND LADA NOT LIKE '%[^0-9]%' AND SERIE_ORIG NOT LIKE '%[^0-9]%' AND SERIE_ORIG <> ''
                      AND LEN(SERIE_ORIG) <= CASE WHEN LEN(LADA) = 2 THEN 4 ELSE 3 END
                      AND N_INI IS NOT NULL AND N_FIN IS NOT NULL AND TIPORED IN ('FIJO', 'MOVIL'))
                SELECT LADA, SERIE, N_INI, N_FIN, TIPORED INTO #p2 FROM y WHERE RN = 1;
                IF NOT EXISTS (SELECT 1 FROM #p2)
                BEGIN
                    SET @msg = CONCAT(@pnm_de, N' no trajo rangos válidos: se conserva el plan cargado.');
                    BEGIN IF @id_corrida IS NULL PRINT CONCAT(N'AVISO: ', @msg); ELSE EXEC ops.sp_log @id_corrida, 'TELEFONOS CYBER', 'AVISO', NULL, @msg; END;
                END
                ELSE
                BEGIN
                    BEGIN TRANSACTION;
                    DELETE FROM cfg.PLAN_NUMERACION;
                    INSERT INTO cfg.PLAN_NUMERACION (LADA, SERIE, N_INI, N_FIN, TIPORED) SELECT LADA, SERIE, N_INI, N_FIN, TIPORED FROM #p2;
                    SET @n = @@ROWCOUNT;
                    COMMIT;
                    SET @msg = CONCAT(N'Plan de numeración tomado de ', @pnm_de, N': ', @n, N' rangos');
                    BEGIN IF @id_corrida IS NULL PRINT CONCAT(N'OK: ', @msg); ELSE EXEC ops.sp_log @id_corrida, 'TELEFONOS CYBER', 'OK', @n, @msg; END;
                END;
            END TRY
            BEGIN CATCH
                IF @@TRANCOUNT > 0 ROLLBACK;
                SET @msg = CONCAT(N'No se pudo leer ', @pnm_de, N' (se usa el plan cargado): ', ERROR_MESSAGE());
                BEGIN IF @id_corrida IS NULL PRINT CONCAT(N'AVISO: ', @msg); ELSE EXEC ops.sp_log @id_corrida, 'TELEFONOS CYBER', 'AVISO', NULL, @msg; END;
            END CATCH;
        END;
    END;
END;
GO
