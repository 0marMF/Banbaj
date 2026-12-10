USE [BNABAJ_486];   -- base del 486 (si la instalas con otro nombre, cámbialo aquí)
GO
/* =====================================================================
   Banbaj · 24 Saldos de temporada (descuentos navideños)
   ---------------------------------------------------------------------
   REQ 2026-091785/787 (Cristian Zacarias, respuestas del 08/12/2026).
   De noviembre a febrero el banco manda en las bases maestras de TDC y
   Consumo un descuento por mes y no manda columna de plazos:

     Mes de la corrida   SALDO1                         SALDO2                    SALDO3
     NOVIEMBRE           columna habitual de 1 pago     columna "… DICIEMBRE"     0
     DICIEMBRE           columna "… DICIEMBRE"          columna "… ENERO"         0
     ENERO               columna "… ENERO"              columna "… FEBRERO"       0
     FEBRERO             columna "… FEBRERO"            0                         0
     Fuera de temporada  columna habitual de 1 pago     columna de plazos         SALDO2 / 3

   La columna de cada mes es la de SALDO1 de la matriz (cfg.ARCHIVO_COLUMNA)
   + ' ' + el mes: TDC "MONTO A CUBRIR 1 PAGO LIQUIDACION DICIEMBRE",
   Consumo "MONTO A 1 PAGO LIQUIDACION DICIEMBRE". Vacía o en cero = 0.
   Hipotecario no entra.

   Parámetros (cfg.PARAMETRO):
     SALDOS_TEMPORADA             1 = temporada encendida (se prende y apaga a mano). De fábrica 0.
     SALDOS_TEMPORADA_MESES       meses de la temporada, en orden (NOVIEMBRE,DICIEMBRE,ENERO,FEBRERO).
                                  Fuera de esos meses se usan las columnas habituales aunque esté encendida.
     SALDOS_TEMPORADA_ARCHIVOS    bases a las que aplica (MAESTRA_TDC,MAESTRA_CONSUMO).
     SALDOS_TEMPORADA_HORA_CAMBIO vacío = el mes es el de la fecha de la corrida. Con una hora (ej. 15:00),
                                  el último día del mes una corrida que empieza a esa hora o después ya
                                  toma el mes siguiente ("el 30 de noviembre por la tarde ya es diciembre").

   Dónde se aplica:
     ops.sp_temporada_mapear   al leer la base (ops.sp_cargar_archivo): cambia de qué columna salen
                               SALDO1 y SALDO2. Las cuentas nuevas y las existentes que vienen en la base
                               toman los valores nuevos (SALDO1-3 están en CAMPOS_ACTUALIZA_EXISTENTES) y
                               viajan a CYBER en el SCBSDOS.
     ops.sp_temporada_ceros    después de la homologación: SALDO3 = 0 y vacíos en 0.
     ops.sp_temporada_act      en cada actualización: recalcula SALDO1-3 de las cuentas de TDC y Consumo
                               con su último renglón de la base maestra (dat.BASE_MAESTRA_CUENTA) y el mes
                               de la corrida. Así, al cambiar de mes, los descuentos cambian aunque todavía
                               no llegue base maestra. Lo que cambia sube a CYBER en el script ACT_PVS_REE
                               (u1actasig, u1vdoasig, u1minasig y u1uso1-3, con el formato del SCBSDOS).
   Cada corrida deja en ops.TEMPORADA_SALDOS qué columnas tomó, y la bitácora el paso SALDOS TEMPORADA.
   Errores 50240-50249.
   ===================================================================== */
SET NOCOUNT ON;
GO

/* Nombre del mes en español y mayúsculas (como viene en los encabezados del banco) */
CREATE OR ALTER FUNCTION cfg.fn_mes_nombre (@f DATE)
RETURNS NVARCHAR(12)
WITH SCHEMABINDING
AS
BEGIN
    RETURN CHOOSE(MONTH(@f), N'ENERO', N'FEBRERO', N'MARZO', N'ABRIL', N'MAYO', N'JUNIO', N'JULIO',
                  N'AGOSTO', N'SEPTIEMBRE', N'OCTUBRE', N'NOVIEMBRE', N'DICIEMBRE');
END;
GO

/* Estado de la temporada para una corrida (y, si se indica, para una base) */
CREATE OR ALTER PROCEDURE ops.sp_temporada_estado
    @id_corrida INT,
    @codigo     VARCHAR(50)   = NULL,          -- NULL = sin revisar la base
    @activa     BIT           = NULL OUTPUT,   -- 1 = se aplican las columnas de temporada
    @mes        NVARCHAR(12)  = NULL OUTPUT,   -- mes que cuenta para la corrida
    @mes_sig    NVARCHAR(12)  = NULL OUTPUT,   -- siguiente mes de la temporada (NULL = último)
    @primero    BIT           = NULL OUTPUT,   -- 1 = primer mes (SALDO1 sale de la columna habitual)
    @encendida  BIT           = NULL OUTPUT,   -- SALDOS_TEMPORADA = 1
    @aplica     BIT           = NULL OUTPUT,   -- la base está en SALDOS_TEMPORADA_ARCHIVOS
    @meses      NVARCHAR(200) = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @cliente VARCHAR(10), @fecha DATE, @inicio DATETIME2(0), @hora TIME(0), @pos INT, @archivos NVARCHAR(400);
    SELECT @cliente = CLIENTE, @fecha = FECHA_PROCESO, @inicio = INICIO FROM ops.CORRIDA WHERE ID_CORRIDA = @id_corrida;
    IF @cliente IS NULL THROW 50240, 'La corrida no existe.', 1;

    SET @encendida = IIF(ISNULL(cfg.fn_param(@cliente, 'SALDOS_TEMPORADA'), N'0') = N'1', 1, 0);
    SET @meses = UPPER(REPLACE(ISNULL(NULLIF(LTRIM(RTRIM(cfg.fn_param(@cliente, 'SALDOS_TEMPORADA_MESES'))), N''),
                                      N'NOVIEMBRE,DICIEMBRE,ENERO,FEBRERO'), N' ', N''));
    SET @archivos = UPPER(REPLACE(ISNULL(NULLIF(LTRIM(RTRIM(cfg.fn_param(@cliente, 'SALDOS_TEMPORADA_ARCHIVOS'))), N''),
                                         N'MAESTRA_TDC,MAESTRA_CONSUMO'), N' ', N''));
    SET @hora = TRY_CONVERT(TIME(0), NULLIF(LTRIM(RTRIM(cfg.fn_param(@cliente, 'SALDOS_TEMPORADA_HORA_CAMBIO'))), N''));
    SET @aplica = CASE WHEN @codigo IS NULL THEN 1
                       WHEN EXISTS (SELECT 1 FROM STRING_SPLIT(@archivos, N',') WHERE value = UPPER(@codigo)) THEN 1 ELSE 0 END;

    /* El último día del mes, desde SALDOS_TEMPORADA_HORA_CAMBIO ya cuenta como el mes siguiente */
    IF @hora IS NOT NULL AND @fecha = EOMONTH(@fecha) AND CAST(@inicio AS DATE) = @fecha AND CAST(@inicio AS TIME(0)) >= @hora
        SET @fecha = DATEADD(DAY, 1, @fecha);
    SET @mes = cfg.fn_mes_nombre(@fecha);

    /* Posición del mes en la lista (0 = primero) y el que sigue */
    DECLARE @l TABLE (POS INT, MES NVARCHAR(20));
    INSERT INTO @l (POS, MES)
    SELECT CAST([key] AS INT), CAST([value] AS NVARCHAR(20)) FROM OPENJSON(N'["' + REPLACE(STRING_ESCAPE(@meses, 'json'), N',', N'","') + N'"]');
    SET @pos = (SELECT MIN(POS) FROM @l WHERE MES = @mes);
    SET @mes_sig = (SELECT MES FROM @l WHERE POS = @pos + 1);
    SET @primero = IIF(@pos = 0, 1, 0);
    SET @activa = IIF(@encendida = 1 AND @aplica = 1 AND @pos IS NOT NULL, 1, 0);
END;
GO

/* Al leer una base (lo llama ops.sp_cargar_archivo con su #map y #hdr): de qué columna salen SALDO1 y SALDO2 */
CREATE OR ALTER PROCEDURE ops.sp_temporada_mapear
    @id_corrida INT,
    @id_archivo INT,
    @codigo     VARCHAR(50)
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @activa BIT, @mes NVARCHAR(12), @mes_sig NVARCHAR(12), @primero BIT, @encendida BIT, @aplica BIT, @meses NVARCHAR(200),
            @base NVARCHAR(200), @p1 INT, @p2 INT, @col1 NVARCHAR(200), @col2 NVARCHAR(200), @msg NVARCHAR(1000), @hay NVARCHAR(1000);
    EXEC ops.sp_temporada_estado @id_corrida, @codigo, @activa OUTPUT, @mes OUTPUT, @mes_sig OUTPUT, @primero OUTPUT,
         @encendida OUTPUT, @aplica OUTPUT, @meses OUTPUT;
    IF @aplica = 0 RETURN;
    SET @base = (SELECT PATRON FROM #map WHERE CAMPO = 'SALDO1');
    IF @base IS NULL RETURN;

    /* Columnas de temporada que trae el archivo (columna de SALDO1 + ' ' + un mes de la lista) */
    SELECT @hay = STRING_AGG(CAST(h.NOMBRE AS NVARCHAR(MAX)), N', ') WITHIN GROUP (ORDER BY h.POS)
    FROM #hdr h
    WHERE EXISTS (SELECT 1 FROM STRING_SPLIT(@meses, N',') m
                  WHERE UPPER(h.NOMBRE) COLLATE Latin1_General_CI_AI LIKE UPPER(@base + N' ' + m.value) COLLATE Latin1_General_CI_AI);

    IF @activa = 0
    BEGIN
        IF @encendida = 0 AND @hay IS NOT NULL
        BEGIN
            SET @msg = CONCAT(N'La base trae columnas de temporada (', LEFT(@hay, 600), N') y SALDOS_TEMPORADA = 0: SALDO1 y SALDO2 salen de las columnas habituales. ',
                              N'Si ya empezó la temporada: UPDATE cfg.PARAMETRO SET VALOR = N''1'' WHERE CLIENTE = ''486'' AND CLAVE = ''SALDOS_TEMPORADA'';');
            INSERT INTO ops.VALIDACION_ENTRADA (ID_CORRIDA, CODIGO, TIPO, CAMPO, ESPERADO, EJEMPLOS, DETIENE)
            VALUES (@id_corrida, @codigo, 'TEMPORADA', 'SALDO1', N'SALDOS_TEMPORADA = 0', LEFT(@msg, 1000), 0);
            EXEC ops.sp_log @id_corrida, 'SALDOS TEMPORADA', 'AVISO', NULL, @msg;
        END
        ELSE IF @encendida = 1
        BEGIN
            SET @msg = CONCAT(N'SALDOS_TEMPORADA = 1, pero ', @mes, N' no es mes de la temporada (', @meses, N'): se usan las columnas habituales. ',
                              N'Si ya terminó: UPDATE cfg.PARAMETRO SET VALOR = N''0'' WHERE CLIENTE = ''486'' AND CLAVE = ''SALDOS_TEMPORADA'';');
            INSERT INTO ops.VALIDACION_ENTRADA (ID_CORRIDA, CODIGO, TIPO, CAMPO, ESPERADO, EJEMPLOS, DETIENE)
            VALUES (@id_corrida, @codigo, 'TEMPORADA', 'SALDO1', @meses, LEFT(@msg, 1000), 0);
            EXEC ops.sp_log @id_corrida, 'SALDOS TEMPORADA', 'AVISO', NULL, @msg;
        END;
        RETURN;
    END;

    /* SALDO1: la columna del mes; en el primer mes (noviembre) es la habitual */
    SELECT @p1 = MIN(POS) FROM #hdr
    WHERE UPPER(NOMBRE) COLLATE Latin1_General_CI_AI LIKE UPPER(@base + N' ' + @mes) COLLATE Latin1_General_CI_AI;
    IF @p1 IS NOT NULL
    BEGIN
        UPDATE #map SET POS = @p1, PATRON = @base + N' ' + @mes, COINCIDENCIAS = 1 WHERE CAMPO = 'SALDO1';
        SET @col1 = @base + N' ' + @mes;
    END
    ELSE
    BEGIN
        SET @col1 = @base;
        IF @primero = 0
        BEGIN
            SET @msg = CONCAT(N'Temporada ', @mes, N': no viene la columna "', @base, N' ', @mes, N'"; SALDO1 sale de la columna habitual "', @base, N'".');
            INSERT INTO ops.VALIDACION_ENTRADA (ID_CORRIDA, CODIGO, TIPO, CAMPO, ESPERADO, EJEMPLOS, DETIENE)
            VALUES (@id_corrida, @codigo, 'TEMPORADA', 'SALDO1', LEFT(@base + N' ' + @mes, 400), LEFT(@msg, 1000), 0);
            EXEC ops.sp_log @id_corrida, 'SALDOS TEMPORADA', 'AVISO', NULL, @msg;
        END;
    END;

    /* SALDO2: la columna del mes siguiente; en el último mes, 0. En temporada no llega la columna de plazos. */
    IF @mes_sig IS NOT NULL
        SELECT @p2 = MIN(POS) FROM #hdr
        WHERE UPPER(NOMBRE) COLLATE Latin1_General_CI_AI LIKE UPPER(@base + N' ' + @mes_sig) COLLATE Latin1_General_CI_AI;
    UPDATE #map SET POS = @p2, PATRON = CASE WHEN @mes_sig IS NULL THEN NULL ELSE @base + N' ' + @mes_sig END,
                    DERIVADO = IIF(@p2 IS NULL, 1, 0), COINCIDENCIAS = IIF(@p2 IS NULL, 0, 1)
    WHERE CAMPO = 'SALDO2';
    SET @col2 = CASE WHEN @p2 IS NOT NULL THEN @base + N' ' + @mes_sig END;
    IF @mes_sig IS NOT NULL AND @p2 IS NULL
    BEGIN
        SET @msg = CONCAT(N'Temporada ', @mes, N': no viene la columna "', @base, N' ', @mes_sig, N'"; SALDO2 queda en 0.');
        INSERT INTO ops.VALIDACION_ENTRADA (ID_CORRIDA, CODIGO, TIPO, CAMPO, ESPERADO, EJEMPLOS, DETIENE)
        VALUES (@id_corrida, @codigo, 'TEMPORADA', 'SALDO2', LEFT(@base + N' ' + @mes_sig, 400), LEFT(@msg, 1000), 0);
        EXEC ops.sp_log @id_corrida, 'SALDOS TEMPORADA', 'AVISO', NULL, @msg;
    END;

    DELETE FROM ops.TEMPORADA_SALDOS WHERE ID_CORRIDA = @id_corrida AND CODIGO = @codigo;
    INSERT INTO ops.TEMPORADA_SALDOS (ID_CORRIDA, CODIGO, MES, MES_SIGUIENTE, COLUMNA_SALDO1, COLUMNA_SALDO2)
    VALUES (@id_corrida, @codigo, @mes, @mes_sig, @col1, @col2);
    SET @msg = CONCAT(@codigo, N' · temporada ', @mes, N': SALDO1 = "', @col1, N'", SALDO2 = ', ISNULL(N'"' + @col2 + N'"', N'0'), N', SALDO3 = 0');
    EXEC ops.sp_log @id_corrida, 'SALDOS TEMPORADA', 'OK', NULL, @msg;
END;
GO

/* Después de la homologación: en las bases que tomaron columnas de temporada, SALDO3 = 0 y los vacíos en 0
   (la homologación habitual pone SALDO3 = SALDO2 / 3) */
CREATE OR ALTER PROCEDURE ops.sp_temporada_ceros
    @id_corrida INT
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @t SYSNAME, @codigo VARCHAR(50), @sql NVARCHAR(MAX), @n INT, @msg NVARCHAR(400);
    DECLARE ct CURSOR LOCAL FAST_FORWARD FOR
        SELECT a.TABLA_DESTINO, t.CODIGO
        FROM ops.TEMPORADA_SALDOS t
        JOIN ops.CORRIDA c ON c.ID_CORRIDA = t.ID_CORRIDA
        JOIN cfg.ARCHIVO a ON a.CLIENTE = c.CLIENTE AND a.CODIGO = t.CODIGO
        WHERE t.ID_CORRIDA = @id_corrida AND OBJECT_ID(a.TABLA_DESTINO) IS NOT NULL
          AND COL_LENGTH(a.TABLA_DESTINO, 'SALDO3') IS NOT NULL;
    OPEN ct; FETCH NEXT FROM ct INTO @t, @codigo;
    WHILE @@FETCH_STATUS = 0
    BEGIN
        SET @sql = N'UPDATE ' + QUOTENAME(PARSENAME(@t, 2)) + N'.' + QUOTENAME(PARSENAME(@t, 1))
                 + N' SET SALDO1 = ISNULL(SALDO1, 0), SALDO2 = ISNULL(SALDO2, 0), SALDO3 = 0 WHERE ID_CORRIDA = @id; SET @n = @@ROWCOUNT;';
        EXEC sp_executesql @sql, N'@id INT, @n INT OUTPUT', @id = @id_corrida, @n = @n OUTPUT;
        SET @msg = CONCAT(@codigo, N': SALDO3 = 0 y vacíos en 0 en ', @n, N' renglones');
        EXEC ops.sp_log @id_corrida, 'SALDOS TEMPORADA', 'OK', @n, @msg;
        FETCH NEXT FROM ct INTO @t, @codigo;
    END;
    CLOSE ct; DEALLOCATE ct;
END;
GO

/* En cada actualización: SALDO1-3 de las cuentas de TDC y Consumo con su último renglón de la base maestra
   y el mes de la corrida. Deja en ops.TEMPORADA_CAMBIO las cuentas que cambiaron (las sube el script ACT_PVS_REE). */
CREATE OR ALTER PROCEDURE ops.sp_temporada_act
    @id_corrida INT
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @cliente VARCHAR(10) = (SELECT CLIENTE FROM ops.CORRIDA WHERE ID_CORRIDA = @id_corrida);
    DECLARE @activa BIT, @mes NVARCHAR(12), @mes_sig NVARCHAR(12), @primero BIT, @encendida BIT, @aplica BIT, @meses NVARCHAR(200),
            @archivos NVARCHAR(400), @codigo VARCHAR(50), @seg VARCHAR(20), @llave SYSNAME, @base NVARCHAR(200), @transf NVARCHAR(1000),
            @sql NVARCHAR(MAX), @n INT, @total INT = 0, @detalle NVARCHAR(1000) = N'', @msg NVARCHAR(2000);
    EXEC ops.sp_temporada_estado @id_corrida, NULL, @activa OUTPUT, @mes OUTPUT, @mes_sig OUTPUT, @primero OUTPUT,
         @encendida OUTPUT, @aplica OUTPUT, @meses OUTPUT;
    DELETE FROM ops.TEMPORADA_CAMBIO WHERE ID_CORRIDA = @id_corrida;
    IF @encendida = 0 RETURN;
    IF @activa = 0
    BEGIN
        SET @msg = CONCAT(N'SALDOS_TEMPORADA = 1, pero ', @mes, N' no es mes de la temporada (', @meses,
                          N'): la actualización no toca SALDO1-3. Si ya terminó, apágalo (SALDOS_TEMPORADA = 0).');
        EXEC ops.sp_log @id_corrida, 'SALDOS TEMPORADA', 'AVISO', NULL, @msg;
        RETURN;
    END;
    SET @archivos = UPPER(REPLACE(ISNULL(NULLIF(LTRIM(RTRIM(cfg.fn_param(@cliente, 'SALDOS_TEMPORADA_ARCHIVOS'))), N''),
                                         N'MAESTRA_TDC,MAESTRA_CONSUMO'), N' ', N''));

    DECLARE ca CURSOR LOCAL FAST_FORWARD FOR
        SELECT a.CODIGO, a.SEGMENTO2, a.LLAVE_DAT, c.PATRON_ENCABEZADO, c.TRANSFORMACION
        FROM cfg.ARCHIVO a
        JOIN cfg.ARCHIVO_COLUMNA c ON c.ID_ARCHIVO = a.ID_ARCHIVO AND c.CAMPO_DESTINO = 'SALDO1' AND c.ACTIVO = 1
        WHERE a.CLIENTE = @cliente AND a.ACTIVO = 1 AND a.GUARDAR_COMPLETO = 1 AND a.SEGMENTO2 IS NOT NULL
          AND c.PATRON_ENCABEZADO IS NOT NULL AND COL_LENGTH('dat.DAT_486', a.LLAVE_DAT) IS NOT NULL
          AND UPPER(a.CODIGO) IN (SELECT value FROM STRING_SPLIT(@archivos, N','))
        ORDER BY a.ORDEN;
    OPEN ca; FETCH NEXT FROM ca INTO @codigo, @seg, @llave, @base, @transf;
    WHILE @@FETCH_STATUS = 0
    BEGIN
        /* Valor de una llave del renglón guardado (el encabezado tal como llegó), convertido como en la carga */
        SET @sql = N'
        INSERT INTO ops.TEMPORADA_CAMBIO (ID_CORRIDA, CUENTA, CUENTA2, SALDO1_ANT, SALDO2_ANT, SALDO3_ANT, SALDO1, SALDO2, SALDO3)
        SELECT @id, d.RIESGO, d.CUENTA2, d.SALDO1, d.SALDO2, d.SALDO3, n.S1, n.S2, 0
        FROM dat.DAT_486 d
        JOIN dat.BASE_MAESTRA_CUENTA m ON m.CLIENTE = d.CLIENTE AND m.CODIGO = @codigo
                                      AND m.LLAVE = CAST(LTRIM(RTRIM(CAST(d.' + QUOTENAME(@llave) + N' AS NVARCHAR(60)))) AS NVARCHAR(60))
        CROSS APPLY (SELECT
            (SELECT TOP (1) j.[value] FROM OPENJSON(m.DATOS) j WHERE UPPER(j.[key]) COLLATE Latin1_General_CI_AI LIKE UPPER(@base + N'' '' + @mes) COLLATE Latin1_General_CI_AI) AS V1,
            (SELECT TOP (1) j.[value] FROM OPENJSON(m.DATOS) j WHERE UPPER(j.[key]) COLLATE Latin1_General_CI_AI LIKE UPPER(@base) COLLATE Latin1_General_CI_AI) AS V1H,
            (SELECT TOP (1) j.[key]   FROM OPENJSON(m.DATOS) j WHERE @mes_sig IS NOT NULL AND UPPER(j.[key]) COLLATE Latin1_General_CI_AI LIKE UPPER(@base + N'' '' + @mes_sig) COLLATE Latin1_General_CI_AI) AS K2,
            (SELECT TOP (1) j.[value] FROM OPENJSON(m.DATOS) j WHERE @mes_sig IS NOT NULL AND UPPER(j.[key]) COLLATE Latin1_General_CI_AI LIKE UPPER(@base + N'' '' + @mes_sig) COLLATE Latin1_General_CI_AI) AS V2,
            (SELECT TOP (1) j.[key]   FROM OPENJSON(m.DATOS) j WHERE UPPER(j.[key]) COLLATE Latin1_General_CI_AI LIKE UPPER(@base + N'' '' + @mes) COLLATE Latin1_General_CI_AI) AS K1) j
        CROSS APPLY (SELECT
            /* SALDO1: columna del mes; en el primer mes la habitual; si la base guardada no la trae, se queda como está */
            CASE WHEN j.K1 IS NOT NULL THEN ISNULL(TRY_CONVERT(DECIMAL(18,2), ' + REPLACE(@transf, N'{v}', N'cfg.fn_texto(j.V1)') + N'), 0)
                 WHEN @primero = 1 THEN ISNULL(TRY_CONVERT(DECIMAL(18,2), ' + REPLACE(@transf, N'{v}', N'cfg.fn_texto(j.V1H)') + N'), 0)
                 ELSE d.SALDO1 END AS S1,
            /* SALDO2: columna del mes siguiente; en el último mes 0; si la base guardada no la trae, se queda como está */
            CASE WHEN @mes_sig IS NULL THEN 0
                 WHEN j.K2 IS NOT NULL THEN ISNULL(TRY_CONVERT(DECIMAL(18,2), ' + REPLACE(@transf, N'{v}', N'cfg.fn_texto(j.V2)') + N'), 0)
                 ELSE d.SALDO2 END AS S2) n
        WHERE d.CLIENTE = @cliente AND d.SEGMENTO2 = @seg
          AND (ISNULL(d.SALDO1, -1) <> ISNULL(n.S1, -1) OR ISNULL(d.SALDO2, -1) <> ISNULL(n.S2, -1) OR ISNULL(d.SALDO3, -1) <> 0);
        SET @n = @@ROWCOUNT;';
        EXEC sp_executesql @sql, N'@id INT, @cliente VARCHAR(10), @codigo VARCHAR(50), @seg VARCHAR(20), @base NVARCHAR(200), @mes NVARCHAR(12), @mes_sig NVARCHAR(12), @primero BIT, @n INT OUTPUT',
             @id = @id_corrida, @cliente = @cliente, @codigo = @codigo, @seg = @seg, @base = @base, @mes = @mes, @mes_sig = @mes_sig, @primero = @primero, @n = @n OUTPUT;
        SET @total += @n;
        SET @detalle += CONCAT(CASE WHEN @detalle <> N'' THEN N' · ' ELSE N'' END, @seg, N' ', @n);
        FETCH NEXT FROM ca INTO @codigo, @seg, @llave, @base, @transf;
    END;
    CLOSE ca; DEALLOCATE ca;

    UPDATE d SET d.SALDO1 = c.SALDO1, d.SALDO2 = c.SALDO2, d.SALDO3 = c.SALDO3, d.ID_CORRIDA_ULT = @id_corrida, d.FE_ULT_ACT = SYSDATETIME()
    FROM dat.DAT_486 d
    JOIN ops.TEMPORADA_CAMBIO c ON c.ID_CORRIDA = @id_corrida AND c.CUENTA = d.RIESGO
    WHERE d.CLIENTE = @cliente;

    SET @msg = CONCAT(N'Temporada ', @mes, N': SALDO1 = descuento de ', @mes, N', SALDO2 = ', ISNULL(N'descuento de ' + @mes_sig, N'0'),
                      N', SALDO3 = 0 · cuentas que cambiaron: ', @total, CASE WHEN @detalle <> N'' THEN N' (' + @detalle + N')' ELSE N'' END,
                      N'. Suben a CYBER en el script ACT_PVS_REE.');
    EXEC ops.sp_log @id_corrida, 'SALDOS TEMPORADA', 'OK', @total, @msg;
END;
GO
