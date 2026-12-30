USE [BNABAJ_486];   -- base del 486 (si la instalas con otro nombre, cámbialo aquí)
GO
/* =====================================================================
   Banbaj · 20 Stored procedures comunes
   ---------------------------------------------------------------------
   ops.sp_log               bitácora por paso
   ops.sp_corrida_iniciar   abre una corrida (ASIG / ACT)
   ops.sp_corrida_finalizar cierra la corrida
   ops.sp_cargar_archivo    carga dinámica de UN archivo (versión corregida de SQLQuery1)
   ops.sp_cargar_proceso    carga todos los archivos activos del proceso y, si la validación de la
                            entrada (sql/22) encontró algo, avisa y detiene (50025)
   ops.sp_homologar         aplica cfg.HOMOLOGACION
   ops.sp_validar           aplica cfg.REGLA de un paso
   ===================================================================== */
SET NOCOUNT ON;
GO

CREATE OR ALTER PROCEDURE ops.sp_log
    @id_corrida INT,
    @paso       VARCHAR(80),
    @estatus    VARCHAR(15),
    @registros  INT            = NULL,
    @mensaje    NVARCHAR(4000) = NULL
AS
BEGIN
    SET NOCOUNT ON;
    INSERT INTO ops.BITACORA (ID_CORRIDA, PASO, ESTATUS, REGISTROS, MENSAJE)
    VALUES (@id_corrida, @paso, @estatus, @registros, @mensaje);
END;
GO

CREATE OR ALTER PROCEDURE ops.sp_corrida_iniciar
    @cliente      VARCHAR(10),
    @proceso      VARCHAR(10),
    @fecha        DATE    = NULL,
    @hora_llegada TIME(0) = NULL,
    @id_corrida   INT OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    /* Candado sobre el DAT: los procesos que lo modifican (asignación, actualización, retiro por solicitud y
       etiquetado) no corren al mismo tiempo. Si uno fallara, su retroceso regresa el DAT completo y borraría lo
       que hizo el otro. El candado de aplicación evita que dos sesiones pasen la revisión a la vez. */
    DECLARE @recurso NVARCHAR(255) = CONCAT(N'BANBAJ_DAT_', @cliente), @r INT, @otra NVARCHAR(200);
    EXEC @r = sp_getapplock @Resource = @recurso, @LockMode = 'Exclusive', @LockOwner = 'Session', @LockTimeout = 30000;
    IF @r < 0
        THROW 50011, 'No se pudo tomar el candado del DAT (otra sesión está abriendo una corrida). Vuelve a intentar.', 1;
    BEGIN TRY
        IF EXISTS (SELECT 1 FROM ops.CORRIDA
                   WHERE CLIENTE = @cliente AND PROCESO = @proceso AND ESTATUS = 'EN_PROCESO')
            THROW 50010, 'Ya hay una corrida en proceso para este cliente y proceso. Ciérrala con ops.sp_corrida_finalizar antes de iniciar otra.', 1;
        SELECT TOP (1) @otra = CONCAT(N'corrida ', ID_CORRIDA, N' (', PROCESO, N')')
        FROM ops.CORRIDA
        WHERE CLIENTE = @cliente AND ESTATUS = 'EN_PROCESO' AND PROCESO IN ('ASIG', 'ACT', 'RET', 'ETI')
          AND @proceso IN ('ASIG', 'ACT', 'RET', 'ETI')
        ORDER BY ID_CORRIDA;
        IF @otra IS NOT NULL
        BEGIN
            DECLARE @m NVARCHAR(400) = CONCAT(N'Hay otra corrida en proceso que modifica el DAT: ', @otra,
                                              N'. Espera a que termine; si se quedó colgada, ciérrala con ops.sp_corrida_finalizar.');
            THROW 50012, @m, 1;
        END;

        INSERT INTO ops.CORRIDA (CLIENTE, PROCESO, FECHA_PROCESO, HORA_LLEGADA)
        VALUES (@cliente, @proceso, ISNULL(@fecha, CAST(GETDATE() AS DATE)), @hora_llegada);
        SET @id_corrida = SCOPE_IDENTITY();
        EXEC sp_set_session_context N'BANBAJ_CORRIDA', @id_corrida;   -- los cambios al DAT de esta sesión son de la corrida (log del DAT, sql/62)
        EXEC sp_releaseapplock @Resource = @recurso, @LockOwner = 'Session';
    END TRY
    BEGIN CATCH
        EXEC sp_releaseapplock @Resource = @recurso, @LockOwner = 'Session';
        THROW;
    END CATCH;
    EXEC ops.sp_log @id_corrida, 'CORRIDA', 'INICIO';
    /* Pruebas de entorno: con el modo de prueba encendido la corrida queda anotada en ops.PRUEBA_CORRIDA
       desde que empieza, para que pruebas_entorno/07 la revierta aunque el script se corte a la mitad.
       Dinámico: las tablas son de sql/85 y pueden no existir (antes de instalarlo o ya limpias). */
    IF @proceso IN ('ACT', 'ASIG') AND OBJECT_ID('ops.PRUEBA_CORRIDA') IS NOT NULL AND OBJECT_ID('ops.PRUEBA_PARAM') IS NOT NULL
        EXEC sp_executesql N'IF EXISTS (SELECT 1 FROM ops.PRUEBA_PARAM WHERE CLIENTE = @c)
                               AND NOT EXISTS (SELECT 1 FROM ops.PRUEBA_CORRIDA WHERE ID_CORRIDA = @id)
                                INSERT INTO ops.PRUEBA_CORRIDA (ID_CORRIDA, PROCESO) VALUES (@id, @p);',
             N'@c VARCHAR(10), @id INT, @p VARCHAR(10)', @c = @cliente, @id = @id_corrida, @p = @proceso;
END;
GO

/* Corrida en silencio: sin correos a Operación/AEM y/o sin CYBER. Queda en ops.CORRIDA (lo leen el envío de correos,
   ops.sp_cyber_ejecutar, el arribo automático y el exportar, también en las vueltas posteriores del job) y en la bitácora.
   Para arribar después una corrida que se corrió sin CYBER:
     UPDATE ops.CORRIDA SET SIN_CYBER = 0 WHERE ID_CORRIDA = <n>;   y luego   EXEC ops.sp_arribar_cyber <n>, 'SALDOS' (o lo que falte) */
CREATE OR ALTER PROCEDURE ops.sp_corrida_silencio
    @id_corrida  INT,
    @sin_correos BIT = 0,
    @sin_cyber   BIT = 0
AS
BEGIN
    SET NOCOUNT ON;
    SET @sin_correos = ISNULL(@sin_correos, 0); SET @sin_cyber = ISNULL(@sin_cyber, 0);
    IF @sin_correos = 0 AND @sin_cyber = 0 RETURN;
    UPDATE ops.CORRIDA SET SIN_CORREOS = @sin_correos, SIN_CYBER = @sin_cyber WHERE ID_CORRIDA = @id_corrida;
    DECLARE @cli VARCHAR(10) = (SELECT CLIENTE FROM ops.CORRIDA WHERE ID_CORRIDA = @id_corrida);
    DECLARE @msg NVARCHAR(1000) = CONCAT(N'Corrida en silencio: ',
        IIF(@sin_correos = 1, CONCAT(N'sin correos a ', ISNULL(NULLIF(cfg.fn_param(@cli, 'CORREO_LISTAS_SILENCIO'), N''), N'OPERACION_ASIG_486,DEVOLUCION_OPERACION_486,DEVOLUCION_AEM_486,AEM_486')), N''),
        IIF(@sin_correos = 1 AND @sin_cyber = 1, N' · ', N''),
        IIF(@sin_cyber = 1, N'sin CYBER (no se ejecuta ningún script ni el arribo automático; los archivos salen completos)', N''));
    EXEC ops.sp_log @id_corrida, 'SILENCIO', 'AVISO', NULL, @msg;
END;
GO


/* Estatus de una corrida que falla: CANCELADA cuando la detuvo una regla a propósito (validación de la entrada o
   llave del layout: 50025; regla de ops.sp_validar que cancela: 50040; devolución arriba del tope: 50100);
   ERROR en cualquier otro caso */
CREATE OR ALTER FUNCTION ops.fn_estatus_fallo (@error INT)
RETURNS VARCHAR(15)
AS
BEGIN
    RETURN CASE WHEN @error IN (50025, 50040, 50100) THEN 'CANCELADA' ELSE 'ERROR' END;
END;
GO

CREATE OR ALTER PROCEDURE ops.sp_corrida_finalizar
    @id_corrida INT,
    @estatus    VARCHAR(15),
    @mensaje    NVARCHAR(4000) = NULL
AS
BEGIN
    SET NOCOUNT ON;
    UPDATE ops.CORRIDA SET ESTATUS = @estatus, FIN = SYSDATETIME(), MENSAJE = @mensaje
    WHERE ID_CORRIDA = @id_corrida;
    EXEC ops.sp_log @id_corrida, 'CORRIDA', @estatus, NULL, @mensaje;
    /* Termina la marca de la sesión: los cambios al DAT que sigan ya no son de esta corrida (log del DAT, sql/62) */
    IF TRY_CONVERT(INT, SESSION_CONTEXT(N'BANBAJ_CORRIDA')) = @id_corrida
        EXEC sp_set_session_context N'BANBAJ_CORRIDA', NULL;
END;
GO

/* ---------------------------------------------------------------------
   Carga dinámica de un archivo.
   Correcciones respecto a SQLQuery1.sql (cliente 526):
   1. La tabla destino se recrea en cada carga: nunca se mezclan días.
   2. FORMAT='CSV' con comillas para txt y csv: "9,999.99" no recorre columnas.
   3. CODEPAGE y fin de línea por archivo (catálogo).
   4. Encabezados localizados por patrón: soporta fechas en el nombre de la columna.
   5. Conversión con TRY_CONVERT: lo que no convierte va a ops.RECHAZO, no aborta todo.
   6. Una fila de ops.ARCHIVO_CARGADO por archivo con leídos / insertados / rechazados.
   7. El nombre del archivo se busca en la carpeta (xp_dirtree) por patrón; si hay
      varios se toma el último por nombre.
   --------------------------------------------------------------------- */
CREATE OR ALTER PROCEDURE ops.sp_cargar_archivo
    @id_corrida INT,
    @id_archivo INT,
    @recibido   BIT OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET @recibido = 0;

    DECLARE @cliente VARCHAR(10), @codigo VARCHAR(50), @ruta NVARCHAR(400), @patron NVARCHAR(200),
            @sep VARCHAR(5), @comillas BIT, @codepage VARCHAR(10), @fdl VARCHAR(10), @fila_enc INT,
            @ncols INT, @ncols_cfg INT, @destino SYSNAME, @obligatorio BIT, @fecha DATE, @err NVARCHAR(4000), @es_prueba BIT;

    SELECT @cliente = a.CLIENTE, @codigo = a.CODIGO, @ruta = a.RUTA, @patron = a.PATRON_NOMBRE,
           @sep = a.SEPARADOR, @comillas = a.CON_COMILLAS, @codepage = a.CODEPAGE, @fdl = a.FIN_DE_LINEA,
           @fila_enc = a.FILA_ENCABEZADO, @ncols_cfg = a.NUM_COLUMNAS, @destino = a.TABLA_DESTINO,
           @obligatorio = a.OBLIGATORIO, @fecha = c.FECHA_PROCESO,
           @es_prueba = CASE WHEN c.PROCESO = 'PRUEBA' THEN 1 ELSE 0 END    -- prueba de lectura: no guarda la base ni el último renglón por cuenta
    FROM cfg.ARCHIVO a
    JOIN ops.CORRIDA c ON c.ID_CORRIDA = @id_corrida
    WHERE a.ID_ARCHIVO = @id_archivo;

    IF @codigo IS NULL THROW 50020, 'Archivo no encontrado en cfg.ARCHIVO.', 1;
    SET @ruta = cfg.fn_ruta(@ruta, @fecha);       -- carpeta del día: C:\Confidencial\BANBAJ\486\ENTRADAS\{AAAA}\{MES}\{DD}\

    DECLARE @validar_layout BIT = CASE WHEN ISNULL(cfg.fn_param(@cliente, 'VALIDAR_LAYOUT'), '1') = '1' THEN 1 ELSE 0 END,
            @validar_datos  BIT = CASE WHEN ISNULL(cfg.fn_param(@cliente, 'VALIDAR_DATOS'), '1') = '1' THEN 1 ELSE 0 END;
    DECLARE @paso VARCHAR(80) = 'CARGA ' + @codigo;
    DECLARE @dest_schema SYSNAME = ISNULL(PARSENAME(@destino, 2), 'stg'),
            @dest_tabla  SYSNAME = PARSENAME(@destino, 1);
    DECLARE @dest_q NVARCHAR(300) = QUOTENAME(@dest_schema) + N'.' + QUOTENAME(@dest_tabla);
    DECLARE @raw_q  NVARCHAR(300) = N'stg.' + QUOTENAME(N'RAW_' + @codigo);
    DECLARE @rawv_q NVARCHAR(300) = N'stg.' + QUOTENAME(N'v_RAW_' + @codigo);

    /* 1. Localiza el archivo en la carpeta */
    SET @patron = REPLACE(REPLACE(REPLACE(@patron,
                  N'{AAAAMMDD}',   CONVERT(CHAR(8), @fecha, 112)),
                  N'{DD-MM-AAAA}', REPLACE(CONVERT(CHAR(10), @fecha, 105), '.', '-')),
                  N'{AAAA-MM-DD}', CONVERT(CHAR(10), @fecha, 23));

    DECLARE @dir TABLE (subdirectory NVARCHAR(512), depth INT, [file] INT);
    DECLARE @archivo NVARCHAR(512), @forzado NVARCHAR(1000) = CAST(SESSION_CONTEXT(CONCAT(N'BANBAJ_ARCH_', @id_archivo)) AS NVARCHAR(1000)),
            @ya NVARCHAR(1000), @es_base BIT = CASE WHEN @es_prueba = 0 AND EXISTS (SELECT 1 FROM cfg.ARCHIVO WHERE ID_ARCHIVO = @id_archivo AND PROCESO = 'ASIG' AND SEGMENTO2 IS NOT NULL) THEN 1 ELSE 0 END;   -- la prueba de lectura lee aunque ya se haya cargado
    IF @forzado IS NOT NULL
    BEGIN
        /* Archivo elegido por el paso de asignación del job (base atrasada o segunda base del día): ruta completa */
        DECLARE @sp INT = (SELECT MIN(p) FROM (VALUES (NULLIF(CHARINDEX(N'\', REVERSE(@forzado)), 0)), (NULLIF(CHARINDEX(N'/', REVERSE(@forzado)), 0))) v(p));
        SET @ruta = LEFT(@forzado, LEN(@forzado) - @sp + 1);
        SET @archivo = RIGHT(@forzado, @sp - 1);
    END
    ELSE
    BEGIN
        INSERT INTO @dir EXEC master.sys.xp_dirtree @ruta, 1, 1;
        /* Si hay varios, el de fecha más reciente en el nombre (DD-MM-AAAA no ordena bien por nombre).
           Las bases (asignación por segmento) que ya cargó otra corrida OK o en proceso no se vuelven a tomar: así una
           segunda base del mismo segmento el mismo día sí entra, y la misma base no se asigna dos veces (si la corrida
           falló o se canceló, a mano sí se puede volver a correr). */
        SELECT TOP (1) @archivo = d.subdirectory
        FROM @dir d
        WHERE d.[file] = 1 AND d.subdirectory LIKE @patron COLLATE Latin1_General_CI_AI
          AND NOT (@es_base = 1 AND EXISTS (SELECT 1 FROM ops.ARCHIVO_CARGADO ac JOIN ops.CORRIDA c ON c.ID_CORRIDA = ac.ID_CORRIDA
                                           WHERE ac.RUTA = @ruta + d.subdirectory AND ac.ESTATUS = 'CARGADO'
                                             AND c.ID_CORRIDA <> @id_corrida AND c.ESTATUS IN ('OK', 'EN_PROCESO') AND c.PROCESO = 'ASIG'))
        ORDER BY cfg.fn_fecha_nombre(d.subdirectory) DESC, d.subdirectory DESC;
        IF @archivo IS NULL AND @es_base = 1
            SELECT TOP (1) @ya = CONCAT(N'YA CARGADO: ', d.subdirectory, N' (corrida ', ac.ID_CORRIDA, N')')
            FROM @dir d
            JOIN ops.ARCHIVO_CARGADO ac ON ac.RUTA = @ruta + d.subdirectory AND ac.ESTATUS = 'CARGADO'
            JOIN ops.CORRIDA c ON c.ID_CORRIDA = ac.ID_CORRIDA AND c.ESTATUS IN ('OK', 'EN_PROCESO') AND c.PROCESO = 'ASIG' AND c.ID_CORRIDA <> @id_corrida
            WHERE d.[file] = 1 AND d.subdirectory LIKE @patron COLLATE Latin1_General_CI_AI
            ORDER BY ac.ID_CORRIDA DESC;
    END;

    IF @ya IS NOT NULL
    BEGIN
        INSERT INTO ops.ARCHIVO_CARGADO (ID_CORRIDA, ID_ARCHIVO, CODIGO, RUTA, ESTATUS)
        VALUES (@id_corrida, @id_archivo, @codigo, LEFT(@ya, 500), 'NO_RECIBIDO');
        EXEC ops.sp_log @id_corrida, @paso, 'AVISO', 0, @ya;
        RETURN;
    END;

    IF @archivo IS NULL
    BEGIN
        INSERT INTO ops.ARCHIVO_CARGADO (ID_CORRIDA, ID_ARCHIVO, CODIGO, RUTA, ESTATUS)
        VALUES (@id_corrida, @id_archivo, @codigo, @ruta + @patron, 'NO_RECIBIDO');
        EXEC ops.sp_log @id_corrida, @paso, 'AVISO', 0, N'No se encontró el archivo con el patrón indicado.';
        IF @obligatorio = 1
            THROW 50021, 'Falta un archivo obligatorio; revisa ops.ARCHIVO_CARGADO.', 1;
        RETURN;
    END;

    DECLARE @path NVARCHAR(1000) = @ruta + @archivo;
    EXEC ops.sp_log @id_corrida, @paso, 'INICIO', NULL, @path;

    /* 1b. Archivo a medio copiar: si se modificó hace menos de ARCHIVO_MIN_ESTABLE minutos no se lee (puede venir incompleto).
       Si el servidor no deja ver la fecha del archivo, se sigue. */
    DECLARE @estable INT = ISNULL(TRY_CONVERT(INT, cfg.fn_param(@cliente, 'ARCHIVO_MIN_ESTABLE')), 10), @min_mod INT;
    IF @estable > 0 AND @es_prueba = 0
    BEGIN
        EXEC ops.sp_archivo_minutos @ruta, @archivo, @min_mod OUTPUT;
        IF @min_mod IS NOT NULL AND @min_mod < @estable
        BEGIN
            SET @err = CONCAT(N'El archivo ', @archivo, N' se modificó hace ', @min_mod, N' minuto(s): puede estar copiándose todavía. ',
                              N'Se lee cuando tenga ', @estable, N' minutos sin cambios (ARCHIVO_MIN_ESTABLE); vuelve a correr en unos minutos.');
            INSERT INTO ops.ARCHIVO_CARGADO (ID_CORRIDA, ID_ARCHIVO, CODIGO, RUTA, ESTATUS)
            VALUES (@id_corrida, @id_archivo, @codigo, @path, 'ERROR');
            EXEC ops.sp_log @id_corrida, @paso, 'ERROR', NULL, @err;
            THROW 50026, @err, 1;
        END;
    END;

    /* 2. Cuántas columnas trae: se cuentan en el renglón de encabezados (respeta las comillas).
          Así el layout no depende de NUM_COLUMNAS: si el banco agrega o quita columnas, se lee igual
          y solo queda un aviso en la bitácora. */
    DECLARE @sql NVARCHAR(MAX), @cols NVARCHAR(MAX) = N'', @colsdef NVARCHAR(MAX) = N'', @i INT = 1;
    CREATE TABLE #linea (L NVARCHAR(MAX));
    SET @sql = N'BULK INSERT #linea FROM ' + QUOTENAME(@path, '''') + N' WITH (ROWTERMINATOR = ' + QUOTENAME(@fdl, '''')
             + CASE WHEN NULLIF(@codepage, '') IS NOT NULL THEN N', CODEPAGE = ' + QUOTENAME(@codepage, '''') ELSE N'' END
             + N', FIRSTROW = ' + CAST(@fila_enc AS NVARCHAR(10)) + N', LASTROW = ' + CAST(@fila_enc AS NVARCHAR(10)) + N');';
    BEGIN TRY
        EXEC (@sql);
    END TRY
    BEGIN CATCH
        SET @err = ERROR_MESSAGE();          -- si no se pudo leer el renglón, se usa NUM_COLUMNAS
    END CATCH;
    DECLARE @enc NVARCHAR(MAX) = (SELECT TOP (1) L FROM #linea), @dentro BIT = 0, @ch NCHAR(1);
    SET @ncols = NULL;
    IF @enc IS NOT NULL
    BEGIN
        SET @enc = REPLACE(@enc, NCHAR(13), N'');
        SET @ncols = 1;
        WHILE @i <= LEN(@enc)
        BEGIN
            SET @ch = SUBSTRING(@enc, @i, 1);
            IF @comillas = 1 AND @ch = N'"'
                SET @dentro = 1 - @dentro
            ELSE IF @dentro = 0 AND @ch = LEFT(@sep, 1)
                SET @ncols += 1;
            SET @i += 1;
        END;
    END;
    IF @ncols IS NULL OR @ncols > 999 SET @ncols = @ncols_cfg;
    IF @ncols <> @ncols_cfg
    BEGIN
        SET @err = CONCAT(N'El archivo trae ', @ncols, N' columnas (cfg.ARCHIVO.NUM_COLUMNAS dice ', @ncols_cfg,
                          N'): se lee con las del archivo. Las columnas se buscan por encabezado, no por posición.');
        EXEC ops.sp_log @id_corrida, @paso, 'AVISO', @ncols, @err;
    END;

    /* 3. Staging crudo: ID + c001..cNNN, todo texto */
    SET @i = 1;
    WHILE @i <= @ncols
    BEGIN
        SET @cols    += CASE WHEN @i > 1 THEN N',' ELSE N'' END + N'c' + RIGHT(N'000' + CAST(@i AS NVARCHAR(4)), 3);
        SET @colsdef += N', c' + RIGHT(N'000' + CAST(@i AS NVARCHAR(4)), 3) + N' NVARCHAR(4000) NULL';
        SET @i += 1;
    END;

    SET @sql = N'DROP VIEW IF EXISTS ' + @rawv_q + N'; DROP TABLE IF EXISTS ' + @raw_q + N';'
             + N'CREATE TABLE ' + @raw_q + N' (ID INT IDENTITY(1,1) NOT NULL' + @colsdef + N');';
    EXEC (@sql);
    -- La vista permite que BULK INSERT llene solo las columnas de texto y el
    -- IDENTITY conserve el orden de las filas del archivo.
    SET @sql = N'CREATE VIEW ' + @rawv_q + N' AS SELECT ' + @cols + N' FROM ' + @raw_q + N';';
    EXEC (@sql);

    SET @sql = N'BULK INSERT ' + @rawv_q + N' FROM ' + QUOTENAME(@path, '''') + N' WITH ('
             + CASE WHEN @comillas = 1 THEN N'FORMAT = ''CSV'', FIELDQUOTE = ''"'', ' ELSE N'' END
             + N'FIELDTERMINATOR = ' + QUOTENAME(@sep, '''')
             + N', ROWTERMINATOR = ' + QUOTENAME(@fdl, '''')
             + CASE WHEN NULLIF(@codepage, '') IS NOT NULL THEN N', CODEPAGE = ' + QUOTENAME(@codepage, '''') ELSE N'' END
             + N', FIRSTROW = 1, KEEPNULLS);';
    BEGIN TRY
        EXEC (@sql);
    END TRY
    BEGIN CATCH
        SET @err = N'BULK INSERT falló (revisa separador, comillas y codificación): ' + ERROR_MESSAGE();
        INSERT INTO ops.ARCHIVO_CARGADO (ID_CORRIDA, ID_ARCHIVO, CODIGO, RUTA, ESTATUS, COLUMNAS) VALUES (@id_corrida, @id_archivo, @codigo, @path, 'ERROR', @ncols);
        EXEC ops.sp_log @id_corrida, @paso, 'ERROR', NULL, @err;
        THROW 50022, @err, 1;
    END CATCH;

    /* 4. Encabezados -> posición de cada columna del catálogo */
    CREATE TABLE #hdr (POS INT, NOMBRE NVARCHAR(4000));
    SET @sql = N'INSERT INTO #hdr (POS, NOMBRE) SELECT v.POS, cfg.fn_texto(v.NOMBRE) FROM ' + @raw_q
             + N' r CROSS APPLY (VALUES ';
    SET @i = 1;
    WHILE @i <= @ncols
    BEGIN
        SET @sql += CASE WHEN @i > 1 THEN N',' ELSE N'' END
                  + N'(' + CAST(@i AS NVARCHAR(4)) + N', r.c' + RIGHT(N'000' + CAST(@i AS NVARCHAR(4)), 3) + N')';
        SET @i += 1;
    END;
    SET @sql += N') v(POS, NOMBRE) WHERE r.ID = @fila;';
    EXEC sp_executesql @sql, N'@fila INT', @fila = @fila_enc;
    DECLARE @encabezados NVARCHAR(MAX) =
        (SELECT N'[' + STRING_AGG(CAST(N'"' + STRING_ESCAPE(ISNULL(NOMBRE, N''), 'json') + N'"' AS NVARCHAR(MAX)), N',') WITHIN GROUP (ORDER BY POS) + N']' FROM #hdr);

    CREATE TABLE #map (CAMPO SYSNAME, POS INT NULL, TIPO_SQL VARCHAR(50), TRANSF NVARCHAR(1000),
                       OBLIGATORIO BIT, PERMITE_VACIO BIT, DERIVADO BIT, PATRON NVARCHAR(200), COINCIDENCIAS INT);
    INSERT INTO #map (CAMPO, POS, TIPO_SQL, TRANSF, OBLIGATORIO, PERMITE_VACIO, DERIVADO, PATRON, COINCIDENCIAS)
    SELECT  c.CAMPO_DESTINO,
            COALESCE(c.POSICION, m.POS),
            c.TIPO_SQL, c.TRANSFORMACION, c.OBLIGATORIO, c.PERMITE_VACIO,
            CASE WHEN c.PATRON_ENCABEZADO IS NULL AND c.POSICION IS NULL THEN 1 ELSE 0 END,
            c.PATRON_ENCABEZADO, m.N
    FROM cfg.ARCHIVO_COLUMNA c
    OUTER APPLY (SELECT MIN(h.POS) AS POS, COUNT(*) AS N FROM #hdr h
                 WHERE UPPER(h.NOMBRE) COLLATE Latin1_General_CI_AI LIKE UPPER(c.PATRON_ENCABEZADO) COLLATE Latin1_General_CI_AI) m
    WHERE c.ID_ARCHIVO = @id_archivo AND c.ACTIVO = 1;

    /* 4b. Saldos de temporada (sql/24): en temporada SALDO1 y SALDO2 salen de las columnas del mes */
    EXEC ops.sp_temporada_mapear @id_corrida, @id_archivo, @codigo;

    /* 5. Validación del layout: con VALIDAR_LAYOUT = 1 cada campo que toma el proceso
          tiene que estar en el archivo, obligatorio u opcional. Si falta uno, el archivo no se carga,
          se siguen revisando los demás archivos y al final ops.sp_cargar_proceso detiene la corrida y
          avisa al equipo de asignaciones (VALIDACION_ENTRADA_486). */
    DECLARE @faltan NVARCHAR(4000) =
        (SELECT STRING_AGG(CAMPO, ', ') FROM #map WHERE POS IS NULL AND DERIVADO = 0 AND (OBLIGATORIO = 1 OR @validar_layout = 1));
    DECLARE @opcionales NVARCHAR(4000) =
        (SELECT STRING_AGG(CAMPO, ', ') FROM #map WHERE POS IS NULL AND DERIVADO = 0 AND OBLIGATORIO = 0 AND @validar_layout = 0);
    IF @validar_layout = 1
    BEGIN
        INSERT INTO ops.VALIDACION_ENTRADA (ID_CORRIDA, CODIGO, TIPO, CAMPO, ESPERADO, DETIENE)
        SELECT @id_corrida, @codigo, 'LAYOUT', CAMPO, LEFT(PATRON, 400), 1 FROM #map WHERE POS IS NULL AND DERIVADO = 0;
        /* Un patrón que coincide con varias columnas no detiene (se toma la primera) pero se avisa */
        INSERT INTO ops.VALIDACION_ENTRADA (ID_CORRIDA, CODIGO, TIPO, CAMPO, ESPERADO, ANOMALOS, EJEMPLOS, DETIENE)
        SELECT @id_corrida, @codigo, 'LAYOUT', CAMPO, LEFT(PATRON, 400), COINCIDENCIAS,
               CONCAT(N'Coincide con ', COINCIDENCIAS, N' columnas; se toma la ', POS), 0
        FROM #map WHERE COINCIDENCIAS > 1 AND DERIVADO = 0;
    END;
    IF @faltan IS NOT NULL
    BEGIN
        SET @err = N'Encabezados no encontrados en el archivo: ' + @faltan;
        INSERT INTO ops.ARCHIVO_CARGADO (ID_CORRIDA, ID_ARCHIVO, CODIGO, RUTA, ESTATUS, ENCABEZADOS, COLUMNAS)
        VALUES (@id_corrida, @id_archivo, @codigo, @path, CASE WHEN @validar_layout = 1 THEN 'LAYOUT' ELSE 'ERROR' END, @encabezados, @ncols);
        EXEC ops.sp_log @id_corrida, @paso, 'ERROR', NULL, @err;
        IF @validar_layout = 0
            THROW 50023, @err, 1;
        /* Los campos que sí se encontraron también se revisan, para que el correo traiga todo de una vez */
        IF @validar_datos = 1
            EXEC ops.sp_validar_datos_archivo @id_corrida, @id_archivo, @raw_q, @fila_enc;
        SET @recibido = 1;
        RETURN;
    END;
    IF @opcionales IS NOT NULL
    BEGIN
        SET @err = N'Encabezados opcionales no encontrados (quedan vacíos): ' + @opcionales;
        EXEC ops.sp_log @id_corrida, @paso, 'AVISO', NULL, @err;
    END

    /* 6. Validación de datos: reglas de cfg.VALIDACION_DATO sobre el texto crudo */
    IF @validar_datos = 1
        EXEC ops.sp_validar_datos_archivo @id_corrida, @id_archivo, @raw_q, @fila_enc;

    /* 6b. Base completa: todas las columnas, tal como llegaron (cfg.ARCHIVO.GUARDAR_COMPLETO) */
    IF @es_prueba = 0 AND EXISTS (SELECT 1 FROM cfg.ARCHIVO WHERE ID_ARCHIVO = @id_archivo AND GUARDAR_COMPLETO = 1)
    BEGIN
        /* Llave JSON = encabezado; vacío -> COL_n, repetido -> nombre_n; el punto se cambia por _ (FOR JSON lo anida) */
        SELECT POS, LEFT(REPLACE(CASE WHEN NULLIF(LTRIM(RTRIM(NOMBRE)), N'') IS NULL THEN CONCAT(N'COL_', POS)
                                      WHEN COUNT(*) OVER (PARTITION BY UPPER(LTRIM(RTRIM(NOMBRE)))) > 1 THEN CONCAT(LTRIM(RTRIM(NOMBRE)), N'_', POS)
                                      ELSE LTRIM(RTRIM(NOMBRE)) END, N'.', N'_'), 128) AS LLAVE
        INTO #llave FROM #hdr;
        DECLARE @json_cols NVARCHAR(MAX) =
            (SELECT STRING_AGG(CAST(N'r.c' + RIGHT(N'000' + CAST(POS AS NVARCHAR(4)), 3) + N' AS ' + QUOTENAME(LLAVE) AS NVARCHAR(MAX)), N', ')
                    WITHIN GROUP (ORDER BY POS) FROM #llave);
        /* Dos versiones por segmento: la vigente pasa a anterior y la anterior se borra.
           (Si la corrida se revierte, ops.sp_revertir_corrida devuelve la anterior a vigente.) */
        DELETE FROM dat.BASE_RECIBIDA WHERE ID_CORRIDA = @id_corrida AND CODIGO = @codigo;
        DELETE FROM dat.BASE_RECIBIDA_ARCHIVO WHERE ID_CORRIDA = @id_corrida AND CODIGO = @codigo;
        DELETE b FROM dat.BASE_RECIBIDA b
        JOIN dat.BASE_RECIBIDA_ARCHIVO a ON a.ID_CORRIDA = b.ID_CORRIDA AND a.CODIGO = b.CODIGO
        WHERE a.CLIENTE = @cliente AND a.CODIGO = @codigo AND a.VIGENTE = 0;
        DELETE FROM dat.BASE_RECIBIDA_ARCHIVO WHERE CLIENTE = @cliente AND CODIGO = @codigo AND VIGENTE = 0;
        UPDATE dat.BASE_RECIBIDA_ARCHIVO SET VIGENTE = 0 WHERE CLIENTE = @cliente AND CODIGO = @codigo AND VIGENTE = 1;
        SET @sql = N'INSERT INTO dat.BASE_RECIBIDA (ID_CORRIDA, CODIGO, FILA, DATOS) '
                 + N'SELECT @id_corrida, @codigo, r.ID, (SELECT ' + @json_cols
                 + N' FOR JSON PATH, WITHOUT_ARRAY_WRAPPER, INCLUDE_NULL_VALUES) FROM ' + @raw_q + N' r WHERE r.ID > @fila AND COALESCE('
                 + (SELECT STRING_AGG(CAST(N'r.c' + RIGHT(N'000' + CAST(POS AS NVARCHAR(4)), 3) AS NVARCHAR(MAX)), N', ') FROM #llave) + N', NULL) IS NOT NULL;';
        EXEC sp_executesql @sql, N'@id_corrida INT, @codigo VARCHAR(50), @fila INT', @id_corrida = @id_corrida, @codigo = @codigo, @fila = @fila_enc;
        INSERT INTO dat.BASE_RECIBIDA_ARCHIVO (ID_CORRIDA, CODIGO, CLIENTE, ARCHIVO, ENCABEZADOS, REGISTROS, VIGENTE)
        SELECT @id_corrida, @codigo, @cliente, @archivo, @encabezados,
               (SELECT COUNT(*) FROM dat.BASE_RECIBIDA WHERE ID_CORRIDA = @id_corrida AND CODIGO = @codigo), 1;
    END;

    /* 7. Tabla destino tipada (se recrea) */
    DECLARE @def NVARCHAR(MAX) =
        (SELECT STRING_AGG(CAST(QUOTENAME(CAMPO) + N' ' + TIPO_SQL + N' NULL' AS NVARCHAR(MAX)), N', ') FROM #map);
    SET @sql = N'DROP TABLE IF EXISTS ' + @dest_q + N'; CREATE TABLE ' + @dest_q
             + N' (ID_CORRIDA INT NOT NULL, FILA INT NOT NULL, ' + @def + N', MOTIVO_RECHAZO NVARCHAR(1000) NULL);';
    EXEC (@sql);

    /* 8. Inserta convirtiendo; arma el motivo de rechazo en el mismo paso */
    DECLARE @lista NVARCHAR(MAX), @exprs NVARCHAR(MAX), @motivo NVARCHAR(MAX);
    SELECT
        @lista = STRING_AGG(CAST(QUOTENAME(CAMPO) AS NVARCHAR(MAX)), N', '),
        @exprs = STRING_AGG(CAST(
                    CASE WHEN POS IS NULL THEN N'CAST(NULL AS ' + TIPO_SQL + N')'
                         ELSE N'TRY_CONVERT(' + TIPO_SQL + N', '
                              + REPLACE(TRANSF, N'{v}', N'cfg.fn_texto(r.c' + RIGHT(N'000' + CAST(POS AS NVARCHAR(4)), 3) + N')')
                              + N')'
                    END + N' AS ' + QUOTENAME(CAMPO) AS NVARCHAR(MAX)), N', '),
        /* Solo las columnas OBLIGATORIAS rechazan el renglón (vacías o no convertibles; con PERMITE_VACIO
           solo las no convertibles). En las opcionales un valor no convertible queda NULL y se reporta como aviso. */
        @motivo = STRING_AGG(CAST(
                    CASE WHEN POS IS NOT NULL AND OBLIGATORIO = 1 THEN
                        N'CASE WHEN x.' + QUOTENAME(CAMPO) + N' IS NULL AND cfg.fn_texto(r.c'
                        + RIGHT(N'000' + CAST(POS AS NVARCHAR(4)), 3) + N') IS NOT NULL THEN N''' + CAMPO + N' inválido; '' END'
                        + CASE WHEN PERMITE_VACIO = 1 THEN N'' ELSE
                          N', CASE WHEN cfg.fn_texto(r.c' + RIGHT(N'000' + CAST(POS AS NVARCHAR(4)), 3)
                        + N') IS NULL THEN N''' + CAMPO + N' vacío; '' END' END
                    END AS NVARCHAR(MAX)), N', ')
    FROM #map;

    SET @sql = N'INSERT INTO ' + @dest_q + N' (ID_CORRIDA, FILA, ' + @lista + N', MOTIVO_RECHAZO) '
             + N'SELECT @id_corrida, r.ID, ' + (SELECT STRING_AGG(CAST(N'x.' + QUOTENAME(CAMPO) AS NVARCHAR(MAX)), N', ') FROM #map)
             + N', NULLIF(CONCAT(N'''', ' + ISNULL(@motivo, N'N''''') + N', N''''), N'''') '
             + N'FROM ' + @raw_q + N' r CROSS APPLY (SELECT ' + @exprs + N') x '
             + N'WHERE r.ID > @fila AND COALESCE(' + (SELECT STRING_AGG(CAST(N'cfg.fn_texto(r.c' + RIGHT(N'000' + CAST(POS AS NVARCHAR(4)), 3) + N')' AS NVARCHAR(MAX)), N', ') FROM #map WHERE POS IS NOT NULL) + N', NULL) IS NOT NULL; SET @n = @@ROWCOUNT;';
    DECLARE @leidos INT;
    EXEC sp_executesql @sql, N'@id_corrida INT, @fila INT, @n INT OUTPUT', @id_corrida = @id_corrida, @fila = @fila_enc, @n = @leidos OUTPUT;

    /* 8b. El último renglón de la base maestra por cuenta (dat.BASE_MAESTRA_CUENTA) se guarda después de la
           homologación (ops.sp_base_maestra_cuenta_guardar), cuando ya existe la llave derivada (RIESGO = CUENTA
           en Consumo e Hipotecario). */

    /* 9. Rechazos -> ops.RECHAZO (con el renglón crudo en JSON) y se quitan del destino */
    SET @sql = N'INSERT INTO ops.RECHAZO (ID_CORRIDA, ORIGEN, FILA, MOTIVO, DATOS) '
             + N'SELECT d.ID_CORRIDA, @codigo, d.FILA, d.MOTIVO_RECHAZO, '
             + N'(SELECT r.* FROM ' + @raw_q + N' r WHERE r.ID = d.FILA FOR JSON PATH, WITHOUT_ARRAY_WRAPPER) '
             + N'FROM ' + @dest_q + N' d WHERE d.MOTIVO_RECHAZO IS NOT NULL; '
             + N'DELETE FROM ' + @dest_q + N' WHERE MOTIVO_RECHAZO IS NOT NULL; '
             + N'SELECT @n = COUNT(*) FROM ' + @dest_q + N';';
    DECLARE @insertados INT;
    EXEC sp_executesql @sql, N'@codigo VARCHAR(50), @n INT OUTPUT', @codigo = @codigo, @n = @insertados OUTPUT;

    /* Aviso: valores no convertibles en columnas opcionales (quedaron NULL) */
    DECLARE @avisos NVARCHAR(MAX) =
        (SELECT STRING_AGG(CAST(N'SELECT ' + QUOTENAME(CAMPO, '''') + N' AS CAMPO, COUNT(*) AS N FROM ' + @raw_q + N' r '
                + N'CROSS APPLY (SELECT TRY_CONVERT(' + TIPO_SQL + N', '
                + REPLACE(TRANSF, N'{v}', N'cfg.fn_texto(r.c' + RIGHT(N'000' + CAST(POS AS NVARCHAR(4)), 3) + N')')
                + N') AS V) x WHERE r.ID > @fila AND x.V IS NULL AND cfg.fn_texto(r.c' + RIGHT(N'000' + CAST(POS AS NVARCHAR(4)), 3)
                + N') NOT IN (N''-'') AND cfg.fn_texto(r.c' + RIGHT(N'000' + CAST(POS AS NVARCHAR(4)), 3) + N') IS NOT NULL' AS NVARCHAR(MAX)),
                N' UNION ALL ')
         FROM #map WHERE POS IS NOT NULL AND OBLIGATORIO = 0 AND TIPO_SQL NOT LIKE '%CHAR%');
    IF @avisos IS NOT NULL
    BEGIN
        SET @sql = N'SELECT @txt = STRING_AGG(CONCAT(CAMPO, N'': '', N), N'', '') FROM (' + @avisos + N') a WHERE N > 0;';
        DECLARE @txt NVARCHAR(4000);
        EXEC sp_executesql @sql, N'@fila INT, @txt NVARCHAR(4000) OUTPUT', @fila = @fila_enc, @txt = @txt OUTPUT;
        IF @txt IS NOT NULL
        BEGIN
            SET @err = N'Valores no convertibles en columnas opcionales (quedan vacíos): ' + @txt;
            EXEC ops.sp_log @id_corrida, @paso, 'AVISO', NULL, @err;
        END;
    END;

    INSERT INTO ops.ARCHIVO_CARGADO (ID_CORRIDA, ID_ARCHIVO, CODIGO, RUTA, LEIDOS, INSERTADOS, RECHAZADOS, ESTATUS, ENCABEZADOS, COLUMNAS)
    VALUES (@id_corrida, @id_archivo, @codigo, @path, @leidos, @insertados, @leidos - @insertados, 'CARGADO', @encabezados, @ncols);
    SET @err = CONCAT(N'Leídos: ', @leidos, N' · rechazados: ', @leidos - @insertados);
    EXEC ops.sp_log @id_corrida, @paso, 'OK', @insertados, @err;
    SET @recibido = 1;

    /* Volumen contra la base anterior del mismo segmento: si trae menos del ASIG_MIN_PCT_BASE_ANTERIOR % de sus cuentas,
       se detiene (archivo incompleto o equivocado). Si es correcta: EXEC sp_set_session_context N'BANBAJ_ACEPTA_VOLUMEN', N'1'; */
    DECLARE @pct INT = ISNULL(TRY_CONVERT(INT, cfg.fn_param(@cliente, 'ASIG_MIN_PCT_BASE_ANTERIOR')), 50), @ant INT, @ant_ruta NVARCHAR(500), @ant_corr INT;
    IF @es_base = 1 AND @pct > 0 AND ISNULL(CAST(SESSION_CONTEXT(N'BANBAJ_ACEPTA_VOLUMEN') AS VARCHAR(5)), '0') <> '1'
    BEGIN
        SELECT TOP (1) @ant = ac.LEIDOS, @ant_ruta = ac.RUTA, @ant_corr = ac.ID_CORRIDA
        FROM ops.ARCHIVO_CARGADO ac
        JOIN ops.CORRIDA c ON c.ID_CORRIDA = ac.ID_CORRIDA AND c.PROCESO = 'ASIG' AND c.ESTATUS = 'OK' AND c.CLIENTE = @cliente
        JOIN cfg.ARCHIVO a ON a.ID_ARCHIVO = ac.ID_ARCHIVO
        WHERE ac.ESTATUS = 'CARGADO' AND ac.ID_CORRIDA <> @id_corrida AND ac.LEIDOS > 0
          AND a.SEGMENTO2 = (SELECT SEGMENTO2 FROM cfg.ARCHIVO WHERE ID_ARCHIVO = @id_archivo)
        ORDER BY ac.ID_CORRIDA DESC;
        IF @ant IS NOT NULL AND @leidos * 100 < @ant * @pct
        BEGIN
            SET @err = CONCAT(N'La base ', @archivo, N' trae ', @leidos, N' cuentas y la anterior del mismo segmento (corrida ', @ant_corr, N') traía ', @ant,
                              N' (', CAST(@leidos * 100.0 / @ant AS DECIMAL(5,1)), N'%; mínimo ', @pct, N'%, ASIG_MIN_PCT_BASE_ANTERIOR). ',
                              N'Puede venir incompleta o ser otro archivo. Si es correcta: EXEC sp_set_session_context N''BANBAJ_ACEPTA_VOLUMEN'', N''1''; y volver a correr la asignación.');
            UPDATE ops.ARCHIVO_CARGADO SET ESTATUS = 'ERROR' WHERE ID_CORRIDA = @id_corrida AND ID_ARCHIVO = @id_archivo;
            EXEC ops.sp_log @id_corrida, @paso, 'ERROR', @leidos, @err;
            THROW 50027, @err, 1;
        END;
    END;
END;
GO

CREATE OR ALTER PROCEDURE ops.sp_cargar_proceso
    @id_corrida INT,
    @recibidos  INT OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @cliente VARCHAR(10), @proceso VARCHAR(10);
    SELECT @cliente = CLIENTE, @proceso = PROCESO FROM ops.CORRIDA WHERE ID_CORRIDA = @id_corrida;

    SET @recibidos = 0;
    DECLARE @id INT, @ok BIT, @fecha DATE = (SELECT FECHA_PROCESO FROM ops.CORRIDA WHERE ID_CORRIDA = @id_corrida),
            @omitidos NVARCHAR(2000);
    /* Bases por archivo: la base que ya cargó otra corrida no se vuelve a tomar (ops.sp_cargar_archivo), pero una segunda
       base del mismo segmento sí. Con archivos elegidos por el paso de asignación del job (sesión BANBAJ_FORZAR = 1) solo se
       cargan esos. */
    DECLARE @forzar BIT = CASE WHEN CAST(SESSION_CONTEXT(N'BANBAJ_FORZAR') AS VARCHAR(5)) = '1' THEN 1 ELSE 0 END;
    DECLARE cur CURSOR LOCAL FAST_FORWARD FOR
        SELECT a.ID_ARCHIVO FROM cfg.ARCHIVO a
        WHERE a.CLIENTE = @cliente AND a.PROCESO = @proceso AND a.ACTIVO = 1
          AND NOT (@forzar = 1 AND @proceso = 'ASIG' AND SESSION_CONTEXT(CONCAT(N'BANBAJ_ARCH_', a.ID_ARCHIVO)) IS NULL)
        ORDER BY a.ORDEN, a.ID_ARCHIVO;
    OPEN cur;
    FETCH NEXT FROM cur INTO @id;
    WHILE @@FETCH_STATUS = 0
    BEGIN
        EXEC ops.sp_cargar_archivo @id_corrida, @id, @ok OUTPUT;
        SET @recibidos += @ok;
        FETCH NEXT FROM cur INTO @id;
    END;
    CLOSE cur; DEALLOCATE cur;
    /* Bases que ya cargó otra corrida: un solo aviso */
    SELECT @omitidos = STRING_AGG(CAST(SUBSTRING(RUTA, 13, 500) AS NVARCHAR(MAX)), N', ')
    FROM ops.ARCHIVO_CARGADO WHERE ID_CORRIDA = @id_corrida AND ESTATUS = 'NO_RECIBIDO' AND RUTA LIKE N'YA CARGADO: %';
    IF @omitidos IS NOT NULL
    BEGIN
        SET @omitidos = CONCAT(N'Bases que ya cargó otra corrida, no se vuelven a tomar: ', @omitidos);
        EXEC ops.sp_log @id_corrida, 'CARGA SEGMENTOS', 'AVISO', NULL, @omitidos;
    END;

    /* Validación de la entrada: ya se revisaron todos los archivos; si alguno no pasó
       (layout o datos), se avisa al equipo de asignaciones con todo lo encontrado y se detiene la corrida.
       Todavía no se tocó el DAT: el equipo corrige (matriz, catálogo, tolerancia o archivo) y la vuelve a correr. */
    IF EXISTS (SELECT 1 FROM ops.VALIDACION_ENTRADA WHERE ID_CORRIDA = @id_corrida AND DETIENE = 1)
    BEGIN
        DECLARE @msg NVARCHAR(2048);
        EXEC ops.sp_validacion_entrada_avisar @id_corrida, @msg OUTPUT;
        THROW 50025, @msg, 1;
    END;

    IF @recibidos = 0 AND @omitidos IS NOT NULL
    BEGIN
        SET @omitidos = CONCAT(N'No llegó ninguna base nueva: ', @omitidos);
        THROW 50024, @omitidos, 1;
    END;
    IF @recibidos = 0
        THROW 50024, 'No se recibió ningún archivo para este proceso.', 1;
END;
GO

/* ---------------------------------------------------------------------
   Último renglón de la base maestra por cuenta (dat.BASE_MAESTRA_CUENTA): lo usan
   las vistas de usuarios (columnas MAESTRA) y los saldos de temporada en la
   actualización (sql/24). Llave = cfg.ARCHIVO.LLAVE_DAT. Se guarda después de la
   homologación, para que en Consumo e Hipotecario exista RIESGO (= CUENTA).
   --------------------------------------------------------------------- */
CREATE OR ALTER PROCEDURE ops.sp_base_maestra_cuenta_guardar
    @id_corrida INT,
    @id_archivo INT
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @cliente VARCHAR(10), @codigo VARCHAR(50), @destino SYSNAME, @es_prueba BIT, @sql NVARCHAR(MAX), @dest_q NVARCHAR(300);
    SELECT @cliente = a.CLIENTE, @codigo = a.CODIGO, @destino = a.TABLA_DESTINO,
           @es_prueba = CASE WHEN c.PROCESO = 'PRUEBA' THEN 1 ELSE 0 END
    FROM cfg.ARCHIVO a JOIN ops.CORRIDA c ON c.ID_CORRIDA = @id_corrida
    WHERE a.ID_ARCHIVO = @id_archivo;
    IF @destino IS NULL OR OBJECT_ID(@destino) IS NULL RETURN;
    SET @dest_q = QUOTENAME(ISNULL(PARSENAME(@destino, 2), 'stg')) + N'.' + QUOTENAME(PARSENAME(@destino, 1));
    DECLARE @llave_dat SYSNAME = (SELECT LLAVE_DAT FROM cfg.ARCHIVO WHERE ID_ARCHIVO = @id_archivo AND GUARDAR_COMPLETO = 1);
    IF @es_prueba = 0 AND @llave_dat IS NOT NULL AND COL_LENGTH(@destino, @llave_dat) IS NOT NULL
    BEGIN
        SET @sql = N';WITH n AS (SELECT CAST(LTRIM(RTRIM(CAST(e.' + QUOTENAME(@llave_dat) + N' AS NVARCHAR(60)))) AS NVARCHAR(60)) AS LLAVE, b.DATOS,
                          ROW_NUMBER() OVER (PARTITION BY LTRIM(RTRIM(CAST(e.' + QUOTENAME(@llave_dat) + N' AS NVARCHAR(60)))) ORDER BY e.FILA DESC) AS RN
                     FROM ' + @dest_q + N' e
                     JOIN dat.BASE_RECIBIDA b ON b.ID_CORRIDA = @id_corrida AND b.CODIGO = @codigo AND b.FILA = e.FILA
                     WHERE NULLIF(LTRIM(RTRIM(CAST(e.' + QUOTENAME(@llave_dat) + N' AS NVARCHAR(60)))), N'''') IS NOT NULL)
            MERGE dat.BASE_MAESTRA_CUENTA AS t
            USING (SELECT LLAVE, DATOS FROM n WHERE RN = 1) AS s
               ON t.CLIENTE = @cliente AND t.CODIGO = @codigo AND t.LLAVE = s.LLAVE
            WHEN MATCHED THEN
                UPDATE SET ID_CORRIDA_ANT = CASE WHEN t.ID_CORRIDA <> @id_corrida THEN t.ID_CORRIDA ELSE t.ID_CORRIDA_ANT END,
                           DATOS_ANT      = CASE WHEN t.ID_CORRIDA <> @id_corrida THEN t.DATOS ELSE t.DATOS_ANT END,
                           ID_CORRIDA = @id_corrida, DATOS = s.DATOS, FE_CARGA = SYSDATETIME()
            WHEN NOT MATCHED THEN
                INSERT (CLIENTE, CODIGO, LLAVE, ID_CORRIDA, DATOS) VALUES (@cliente, @codigo, s.LLAVE, @id_corrida, s.DATOS);';
        EXEC sp_executesql @sql, N'@id_corrida INT, @codigo VARCHAR(50), @cliente VARCHAR(10)', @id_corrida = @id_corrida, @codigo = @codigo, @cliente = @cliente;
    END;

END;
GO

/* ---------------------------------------------------------------------
   Homologación: ejecuta cfg.HOMOLOGACION en ORDEN sobre las tablas que
   existen en esta corrida (si un segmento no llegó, su tabla no existe
   o no tiene filas de esta corrida y se omite).
   --------------------------------------------------------------------- */
CREATE OR ALTER PROCEDURE ops.sp_homologar
    @id_corrida INT,
    @tabla      SYSNAME = NULL          -- NULL = todas las del proceso
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @cliente VARCHAR(10), @proceso VARCHAR(10), @fecha DATE;
    SELECT @cliente = CLIENTE, @proceso = PROCESO, @fecha = FECHA_PROCESO FROM ops.CORRIDA WHERE ID_CORRIDA = @id_corrida;

    DECLARE @id INT, @t SYSNAME, @campo SYSNAME, @valor NVARCHAR(1000), @cond NVARCHAR(1000), @desc NVARCHAR(400),
            @sql NVARCHAR(MAX), @n INT, @total INT = 0, @reglas INT = 0, @err NVARCHAR(4000);

    DECLARE cur CURSOR LOCAL FAST_FORWARD FOR
        SELECT ID, TABLA, CAMPO_DESTINO, VALOR, CONDICION, DESCRIPCION
        FROM cfg.HOMOLOGACION
        WHERE CLIENTE = @cliente AND PROCESO = @proceso AND ACTIVO = 1
          AND (@tabla IS NULL OR TABLA = @tabla)
          AND OBJECT_ID(TABLA) IS NOT NULL
        ORDER BY TABLA, ORDEN, ID;
    OPEN cur;
    FETCH NEXT FROM cur INTO @id, @t, @campo, @valor, @cond, @desc;
    WHILE @@FETCH_STATUS = 0
    BEGIN
        SET @valor = REPLACE(REPLACE(@valor, N'{FECHA}', CONVERT(CHAR(8), @fecha, 112)), N'{CLIENTE}', @cliente);
        SET @cond  = REPLACE(REPLACE(@cond,  N'{FECHA}', CONVERT(CHAR(8), @fecha, 112)), N'{CLIENTE}', @cliente);
        SET @sql = N'UPDATE t SET ' + QUOTENAME(@campo) + N' = ' + @valor
                 + N' FROM ' + QUOTENAME(PARSENAME(@t, 2)) + N'.' + QUOTENAME(PARSENAME(@t, 1)) + N' t'
                 /* Tablas de trabajo: solo la corrida; tablas fijas (dat.DAT_486): solo el cliente */
                 + CASE WHEN COL_LENGTH(@t, 'ID_CORRIDA') IS NOT NULL THEN N' WHERE t.ID_CORRIDA = @id_corrida'
                        WHEN COL_LENGTH(@t, 'CLIENTE') IS NOT NULL THEN N' WHERE t.CLIENTE = @cliente'
                        ELSE N' WHERE 1 = 1' END
                 + CASE WHEN @cond IS NOT NULL THEN N' AND (' + @cond + N')' ELSE N'' END + N'; SET @n = @@ROWCOUNT;';
        BEGIN TRY
            EXEC sp_executesql @sql, N'@id_corrida INT, @cliente VARCHAR(10), @n INT OUTPUT', @id_corrida = @id_corrida, @cliente = @cliente, @n = @n OUTPUT;
        END TRY
        BEGIN CATCH
            SET @err = CONCAT(N'Homologación ID ', @id, N' (', @t, N'.', @campo, N'): ', ERROR_MESSAGE());
            EXEC ops.sp_log @id_corrida, 'HOMOLOGACION', 'ERROR', NULL, @err;
            THROW 50030, @err, 1;
        END CATCH;
        SET @total += @n; SET @reglas += 1;
        FETCH NEXT FROM cur INTO @id, @t, @campo, @valor, @cond, @desc;
    END;
    CLOSE cur; DEALLOCATE cur;
    SET @err = CONCAT(@reglas, N' reglas aplicadas', ISNULL(N' sobre ' + @tabla, N''));
    EXEC ops.sp_log @id_corrida, 'HOMOLOGACION', 'OK', @total, @err;
END;
GO

/* ---------------------------------------------------------------------
   Validación por paso (cfg.REGLA).
   Las tablas stg.* se filtran por ID_CORRIDA; las tablas dat.* se evalúan completas.
   --------------------------------------------------------------------- */
CREATE OR ALTER PROCEDURE ops.sp_validar
    @id_corrida INT,
    @paso       VARCHAR(30)
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @cliente VARCHAR(10), @proceso VARCHAR(10), @fecha DATE;
    SELECT @cliente = CLIENTE, @proceso = PROCESO, @fecha = FECHA_PROCESO FROM ops.CORRIDA WHERE ID_CORRIDA = @id_corrida;

    DECLARE @id INT, @codigo VARCHAR(60), @t SYSNAME, @cond NVARCHAR(2000), @evalua VARCHAR(10), @umbral INT,
            @accion VARCHAR(10), @msg NVARCHAR(400), @plantilla VARCHAR(60),
            @sql NVARCHAR(MAX), @from NVARCHAR(MAX), @n INT, @disparada BIT, @cancelar NVARCHAR(4000) = NULL;

    DECLARE cur CURSOR LOCAL FAST_FORWARD FOR
        SELECT ID, CODIGO, TABLA, CONDICION, EVALUA, UMBRAL, ACCION, MENSAJE, PLANTILLA_CORREO
        FROM cfg.REGLA
        WHERE CLIENTE = @cliente AND PROCESO = @proceso AND PASO = @paso AND ACTIVO = 1
          AND OBJECT_ID(TABLA) IS NOT NULL
        ORDER BY ORDEN, ID;
    OPEN cur;
    FETCH NEXT FROM cur INTO @id, @codigo, @t, @cond, @evalua, @umbral, @accion, @msg, @plantilla;
    WHILE @@FETCH_STATUS = 0
    BEGIN
        SET @cond = REPLACE(REPLACE(@cond, N'{FECHA}', CONVERT(CHAR(8), @fecha, 112)), N'{CLIENTE}', @cliente);
        SET @from = N' FROM ' + QUOTENAME(PARSENAME(@t, 2)) + N'.' + QUOTENAME(PARSENAME(@t, 1)) + N' t WHERE ('
                  + @cond + N')'
                  + CASE WHEN PARSENAME(@t, 2) = 'stg' THEN N' AND t.ID_CORRIDA = @id_corrida' ELSE N'' END;

        SET @sql = N'SELECT @n = COUNT(*)' + @from + N';';
        EXEC sp_executesql @sql, N'@id_corrida INT, @n INT OUTPUT', @id_corrida = @id_corrida, @n = @n OUTPUT;

        SET @disparada = CASE WHEN @evalua = 'FILAS' AND @n >= @umbral THEN 1
                              WHEN @evalua = 'SIN_FILAS' AND @n = 0 THEN 1 ELSE 0 END;
        IF @disparada = 1
        BEGIN
            DECLARE @est VARCHAR(15) = CASE WHEN @accion = 'CANCELAR' THEN 'ERROR' ELSE 'AVISO' END;
            EXEC ops.sp_log @id_corrida, @codigo, @est, @n, @msg;

            DECLARE @detalle NVARCHAR(MAX) = NULL;
            IF @accion = 'EXCLUIR'
            BEGIN
                /* Detalle para el correo (hasta 200 filas), antes de quitarlas */
                SET @sql = N'SELECT @detalle = STRING_AGG(CAST(x.J AS NVARCHAR(MAX)), N''' + NCHAR(10) + N''') FROM (SELECT TOP (200) '
                         + N'(SELECT t.* FOR JSON PATH, WITHOUT_ARRAY_WRAPPER) AS J' + @from + N') x;';
                EXEC sp_executesql @sql, N'@id_corrida INT, @detalle NVARCHAR(MAX) OUTPUT', @id_corrida = @id_corrida, @detalle = @detalle OUTPUT;

                SET @sql = N'INSERT INTO ops.RECHAZO (ID_CORRIDA, ORIGEN, FILA, MOTIVO, DATOS) '
                         + N'SELECT @id_corrida, @codigo, NULL, @msg, (SELECT t.* FOR JSON PATH, WITHOUT_ARRAY_WRAPPER)' + @from + N'; '
                         + N'DELETE t' + @from + N';';
                EXEC sp_executesql @sql, N'@id_corrida INT, @codigo VARCHAR(60), @msg NVARCHAR(400)',
                     @id_corrida = @id_corrida, @codigo = @codigo, @msg = @msg;
            END
            ELSE IF @accion = 'DEVOLVER'
            BEGIN
                /* Llave del DAT: en el DAT y el layout es RIESGO (CUENTA es la cuenta creada); en las tablas de trabajo
                   de la actualización (stg.SALDOS_486) la columna CUENTA ya trae la llave */
                DECLARE @kcol SYSNAME = CASE WHEN @t IN ('dat.DAT_486', 'stg.LAYOUT_486') THEN 'RIESGO' ELSE 'CUENTA' END;
                SET @sql = N'INSERT INTO ops.DEVOLUCION (ID_CORRIDA, CLIENTE, CUENTA, SEGMENTO2, MOTIVO, ORIGEN) '
                         + N'SELECT DISTINCT @id_corrida, @cliente, t.' + @kcol + N', t.SEGMENTO2, @msg, @codigo' + @from
                         + N' AND t.' + @kcol + N' IS NOT NULL AND NOT EXISTS (SELECT 1 FROM ops.DEVOLUCION x WHERE x.ID_CORRIDA = @id_corrida AND x.CUENTA = t.' + @kcol + N');';
                EXEC sp_executesql @sql, N'@id_corrida INT, @cliente VARCHAR(10), @codigo VARCHAR(60), @msg NVARCHAR(400)',
                     @id_corrida = @id_corrida, @cliente = @cliente, @codigo = @codigo, @msg = @msg;
            END
            ELSE IF @accion = 'CANCELAR'
                SET @cancelar = CONCAT(@cancelar, @msg, N' (', @n, N'); ');

            IF @plantilla IS NOT NULL
            BEGIN
                DECLARE @json NVARCHAR(MAX) = (SELECT @codigo AS REGLA, @msg AS MENSAJE, @n AS REGISTROS, ISNULL(@detalle, N'') AS DETALLE
                                               FOR JSON PATH, WITHOUT_ARRAY_WRAPPER);
                EXEC mail.sp_enviar @plantilla = @plantilla, @id_corrida = @id_corrida, @valores = @json;
            END;
        END;
        FETCH NEXT FROM cur INTO @id, @codigo, @t, @cond, @evalua, @umbral, @accion, @msg, @plantilla;
    END;
    CLOSE cur; DEALLOCATE cur;

    IF @cancelar IS NOT NULL
        THROW 50040, @cancelar, 1;
END;
GO
