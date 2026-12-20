USE [BNABAJ_486];
GO
/* =====================================================================
   Controles de operación (diciembre 2026)
   ---------------------------------------------------------------------
   1. Bloqueo del job: si un paso falla (actualización o asignación con
      error, o los gescar no salen bien), el job se detiene y queda
      bloqueado con el motivo hasta que alguien lo revise y lo libere.
      Mientras está bloqueado, los pasos 1 a 4 no hacen nada; el paso 5
      (revisión de correos) sigue, porque solo avisa.
        EXEC ops.sp_job_estado;
        EXEC ops.sp_liberar_job @motivo = N'qué se revisó y corrigió';
   2. Archivo a medio copiar: el job no toma un archivo que se modificó en
      los últimos ARCHIVO_MIN_ESTABLE minutos (10); a mano se detiene.
   3. Volumen contra la base anterior: si una base trae menos del
      ASIG_MIN_PCT_BASE_ANTERIOR % (50) de las cuentas de la base anterior
      del mismo segmento, la asignación se detiene (archivo incompleto o
      equivocado). Si es correcta:
        EXEC sp_set_session_context N'BANBAJ_ACEPTA_VOLUMEN', N'1';
        EXEC ops.sp_asignacion_486 @fecha = '...';
   4. Cuadre de conteos de la asignación (ops.sp_cuadre_corrida): lo que
      entró de las bases = layout + excluidas por reglas; cada cuenta quedó
      en el DAT, en devolución o de baja; el SCBSDOS trae todo el DAT.
   5. Archivos escritos contra lo generado: ops.sp_exportar_salidas vuelve
      a contar los renglones en disco (ops.sp_archivo_contar_lineas).
   6. Historial de parámetros (cfg.PARAMETRO_HISTORIAL) y de cambios
      directos al DAT (ops.DAT_CAMBIO_DIRECTO), por trigger.
   7. Verificación de lo que se actualizó en CYBER (ops.sp_cyber_verificar):
      saldos, vencido, pago mínimo, PVS y retiro. Si no quedó, avisa para
      correr el script a mano.
   ===================================================================== */

/* ---------- 1. Bloqueo del job ---------- */
IF OBJECT_ID('ops.JOB_BLOQUEO') IS NULL
CREATE TABLE ops.JOB_BLOQUEO (
    ID             INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_JOB_BLOQUEO PRIMARY KEY,
    FECHA          DATETIME2(0)   NOT NULL CONSTRAINT DF_JOB_BLOQUEO_FE DEFAULT SYSDATETIME(),
    PASO           VARCHAR(40)    NOT NULL,
    ID_CORRIDA     INT            NULL,
    MOTIVO         NVARCHAR(2000) NOT NULL,
    ACTIVO         BIT            NOT NULL CONSTRAINT DF_JOB_BLOQUEO_ACT DEFAULT 1,
    ORIGEN         VARCHAR(10)    NOT NULL CONSTRAINT DF_JOB_BLOQUEO_ORIGEN
        DEFAULT (CASE WHEN CAST(SESSION_CONTEXT(N'BANBAJ_ORIGEN') AS VARCHAR(10)) = 'JOB' OR APP_NAME() LIKE 'SQLAgent%' THEN 'JOB' ELSE 'MANUAL' END),
    LIBERADO_POR   NVARCHAR(128)  NULL,
    FE_LIBERADO    DATETIME2(0)   NULL,
    MOTIVO_LIBERA  NVARCHAR(1000) NULL
);
GO

/* Bloquea (si no hay ya un bloqueo activo) y manda hallazgo */
CREATE OR ALTER PROCEDURE ops.sp_job_bloquear
    @paso       VARCHAR(40),
    @id_corrida INT = NULL,
    @motivo     NVARCHAR(2000)
AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS (SELECT 1 FROM ops.JOB_BLOQUEO WHERE ACTIVO = 1) RETURN;
    INSERT INTO ops.JOB_BLOQUEO (PASO, ID_CORRIDA, MOTIVO) VALUES (@paso, @id_corrida, LEFT(@motivo, 2000));
    DECLARE @m NVARCHAR(4000) = CONCAT(N'Job bloqueado en el paso ', @paso, N': ', @motivo), @c INT = ISNULL(@id_corrida, (SELECT MAX(ID_CORRIDA) FROM ops.CORRIDA));
    IF @c IS NOT NULL EXEC ops.sp_log @c, 'JOB BLOQUEADO', 'ERROR', NULL, @m;
    BEGIN TRY
        EXEC mail.sp_hallazgo @c, N'Job bloqueado', @m,
             N'El job no sigue con nada (salvo revisar correos) hasta que se revise. Corregir la causa y liberar: EXEC ops.sp_liberar_job @motivo = N''qué se revisó y corrigió''; Para ver el estado: EXEC ops.sp_job_estado;';
    END TRY
    BEGIN CATCH
    END CATCH;
END;
GO

CREATE OR ALTER FUNCTION ops.fn_job_bloqueo ()
RETURNS NVARCHAR(2200)
AS
BEGIN
    RETURN (SELECT TOP (1) CONCAT(N'BLOQUEADO desde ', CONVERT(CHAR(16), FECHA, 120), N' (paso ', PASO,
                                  CASE WHEN ID_CORRIDA IS NOT NULL THEN CONCAT(N', corrida ', ID_CORRIDA) ELSE N'' END, N'): ', MOTIVO)
            FROM ops.JOB_BLOQUEO WHERE ACTIVO = 1 ORDER BY ID);
END;
GO

/* Errores que bloquean aunque el paso siga (se registran en la bitácora sin detener la corrida): escribir archivos y avisar,
   gescar, recuento en disco y cierre del retiro. Los de teléfonos, correos, blanqueo, cuadre de pagos y CYBER solo avisan. */
CREATE OR ALTER FUNCTION ops.fn_paso_bloquea (@paso VARCHAR(80))
RETURNS BIT
AS
BEGIN
    RETURN CASE WHEN @paso IN ('EXPORTAR AUTOMATICO', 'GESCAR SIN TELEFONO', 'ARCHIVO VERIFICADO', 'CUADRE CORRIDA', 'RETIRO ARCHIVOS', 'RETIRO CERRAR')
                THEN 1 ELSE 0 END;
END;
GO

/* Revisa la bitácora desde @desde (ID) y bloquea si quedó un error de los que bloquean */
CREATE OR ALTER PROCEDURE ops.sp_job_revisar
    @desde     BIGINT,
    @paso      VARCHAR(40),
    @bloqueado BIT = 0 OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @c INT, @m NVARCHAR(2000);
    SET @bloqueado = 0;
    SELECT TOP (1) @c = b.ID_CORRIDA, @m = CONCAT(b.PASO, N' (corrida ', b.ID_CORRIDA, N'): ', b.MENSAJE)
    FROM ops.BITACORA b WHERE b.ID > @desde AND b.ESTATUS = 'ERROR' AND ops.fn_paso_bloquea(b.PASO) = 1
    ORDER BY b.ID;
    IF @c IS NOT NULL
    BEGIN
        EXEC ops.sp_job_bloquear @paso, @c, @m;
        SET @bloqueado = 1;
    END;
END;
GO

CREATE OR ALTER PROCEDURE ops.sp_job_estado
AS
BEGIN
    SET NOCOUNT ON;
    SELECT CASE WHEN EXISTS (SELECT 1 FROM ops.JOB_BLOQUEO WHERE ACTIVO = 1) THEN N'BLOQUEADO' ELSE N'LIBRE' END AS ESTADO,
           ISNULL(ops.fn_job_bloqueo(), N'—') AS MOTIVO;
    SELECT TOP (10) ID, FECHA, PASO, ID_CORRIDA, MOTIVO, ORIGEN, CASE WHEN ACTIVO = 1 THEN N'ACTIVO' ELSE N'LIBERADO' END AS ESTADO,
           LIBERADO_POR, FE_LIBERADO, MOTIVO_LIBERA
    FROM ops.JOB_BLOQUEO ORDER BY ID DESC;
END;
GO

/* Libera el job: queda quién, cuándo y por qué */
CREATE OR ALTER PROCEDURE ops.sp_liberar_job
    @motivo NVARCHAR(1000)
AS
BEGIN
    SET NOCOUNT ON;
    IF NULLIF(LTRIM(RTRIM(@motivo)), N'') IS NULL OR LEN(LTRIM(RTRIM(@motivo))) < 10
        THROW 50950, 'Escribe en @motivo qué se revisó y corrigió (mínimo 10 caracteres).', 1;
    IF NOT EXISTS (SELECT 1 FROM ops.JOB_BLOQUEO WHERE ACTIVO = 1)
    BEGIN
        SELECT N'El job no estaba bloqueado' AS RESULTADO;
        RETURN;
    END;
    DECLARE @c INT, @m NVARCHAR(4000);
    SELECT TOP (1) @c = ISNULL(ID_CORRIDA, (SELECT MAX(ID_CORRIDA) FROM ops.CORRIDA)) FROM ops.JOB_BLOQUEO WHERE ACTIVO = 1 ORDER BY ID;
    UPDATE ops.JOB_BLOQUEO SET ACTIVO = 0, LIBERADO_POR = ORIGINAL_LOGIN(), FE_LIBERADO = SYSDATETIME(), MOTIVO_LIBERA = @motivo WHERE ACTIVO = 1;
    SET @m = CONCAT(N'Job liberado por ', ORIGINAL_LOGIN(), N': ', @motivo);
    IF @c IS NOT NULL EXEC ops.sp_log @c, 'JOB LIBERADO', 'OK', NULL, @m;
    SELECT N'Job liberado: la siguiente vuelta sigue donde se quedó' AS RESULTADO, ORIGINAL_LOGIN() AS LIBERADO_POR;
END;
GO

/* ---------- 2. Archivo a medio copiar ---------- */
/* Minutos desde la última escritura del archivo (NULL si no se puede saber: sin VIEW SERVER STATE o sin acceso).
   La hora del archivo trae zona horaria: se compara contra SYSDATETIMEOFFSET() (hora local con su zona). Comparar contra
   SYSDATETIME() (sin zona) daba 360 minutos de diferencia en CDMX (UTC-6) y salían minutos negativos. Si aun así sale
   negativo (reloj del servidor de archivos adelantado), se toma 0: el archivo se acaba de modificar. */
CREATE OR ALTER PROCEDURE ops.sp_archivo_minutos
    @carpeta NVARCHAR(400),
    @archivo NVARCHAR(512),
    @minutos INT OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET @minutos = NULL;
    BEGIN TRY
        SELECT @minutos = DATEDIFF(MINUTE, last_write_time, SYSDATETIMEOFFSET())
        FROM sys.dm_os_enumerate_filesystem(@carpeta, @archivo) WHERE is_directory = 0;
    END TRY
    BEGIN CATCH
        SET @minutos = NULL;
    END CATCH;
    IF @minutos < 0 SET @minutos = 0;
END;
GO

/* ---------- 4. Cuadre de conteos de la asignación ---------- */
/* Se corre al terminar de generar las salidas (dentro de la corrida): si no cuadra, la asignación falla, el DAT se
   regresa solo y el job se bloquea.
     a. Lo leído de las bases = lo que entró al layout + lo excluido por reglas (los rechazos por conversión no entran a la base)
     b. Cada cuenta del layout quedó en el DAT, en devolución o dada de baja en esta corrida
     c. El SCBSDOS trae una línea por cuenta del DAT */
CREATE OR ALTER PROCEDURE ops.sp_cuadre_corrida
    @id_corrida INT
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @cliente VARCHAR(10), @proceso VARCHAR(10), @dat INT, @sdos INT, @leidos INT, @rechazados INT, @insertados INT,
            @layout INT, @excluidas INT, @perdidas INT, @ej NVARCHAR(MAX), @msg NVARCHAR(4000);
    SELECT @cliente = CLIENTE, @proceso = PROCESO FROM ops.CORRIDA WHERE ID_CORRIDA = @id_corrida;
    IF @proceso <> 'ASIG' RETURN;
    SELECT @leidos = SUM(ac.LEIDOS), @rechazados = SUM(ac.RECHAZADOS), @insertados = SUM(ac.INSERTADOS)
    FROM ops.ARCHIVO_CARGADO ac JOIN cfg.ARCHIVO a ON a.ID_ARCHIVO = ac.ID_ARCHIVO
    WHERE ac.ID_CORRIDA = @id_corrida AND ac.ESTATUS = 'CARGADO' AND a.PROCESO = 'ASIG' AND a.SEGMENTO2 IS NOT NULL;
    SET @layout = (SELECT COUNT(*) FROM stg.LAYOUT_486 WHERE ID_CORRIDA = @id_corrida);
    SET @excluidas = (SELECT COUNT(*) FROM ops.RECHAZO x
                      WHERE x.ID_CORRIDA = @id_corrida
                        AND EXISTS (SELECT 1 FROM cfg.REGLA r WHERE r.CLIENTE = @cliente AND r.CODIGO = x.ORIGEN AND r.ACCION = 'EXCLUIR'
                                      AND (r.TABLA = 'stg.LAYOUT_486' OR r.TABLA IN (SELECT a.TABLA_DESTINO FROM cfg.ARCHIVO a
                                                                                     WHERE a.CLIENTE = @cliente AND a.PROCESO = 'ASIG' AND a.SEGMENTO2 IS NOT NULL))));
    SET @dat = (SELECT COUNT(*) FROM dat.DAT_486 WHERE CLIENTE = @cliente);
    SET @sdos = (SELECT COUNT(*) FROM ops.SALIDA_LINEA WHERE ID_CORRIDA = @id_corrida AND ARCHIVO = 'SCBSDOS');
    SELECT l.RIESGO INTO #perdidas
    FROM stg.LAYOUT_486 l
    WHERE l.ID_CORRIDA = @id_corrida
      AND NOT EXISTS (SELECT 1 FROM dat.DAT_486 d WHERE d.RIESGO = l.RIESGO)
      AND NOT EXISTS (SELECT 1 FROM ops.DEVOLUCION v WHERE v.ID_CORRIDA = @id_corrida AND v.CUENTA = l.RIESGO)
      AND NOT EXISTS (SELECT 1 FROM dat.HISTORIA_FOLIO h WHERE h.CLIENTE = @cliente AND h.CUENTA = l.RIESGO AND h.ID_CORRIDA_BAJA = @id_corrida);
    SET @perdidas = (SELECT COUNT(*) FROM #perdidas);
    SET @ej = (SELECT STRING_AGG(CAST(cfg.fn_enmascarar(RIESGO) AS NVARCHAR(MAX)), N', ') FROM (SELECT TOP (5) RIESGO FROM #perdidas ORDER BY RIESGO) e);

    IF ISNULL(@insertados, 0) <> @layout + @excluidas OR @sdos <> @dat OR @perdidas > 0
    BEGIN
        SET @msg = CONCAT(N'Los conteos de la asignación no cuadran: ',
                          CASE WHEN ISNULL(@insertados, 0) <> @layout + @excluidas
                               THEN CONCAT(N'de las bases entraron ', ISNULL(@insertados, 0), N' cuentas (leídas ', ISNULL(@leidos, 0), N', rechazadas ', ISNULL(@rechazados, 0),
                                           N') y en el layout hay ', @layout, N' + ', @excluidas, N' excluidas por reglas. ') ELSE N'' END,
                          CASE WHEN @sdos <> @dat THEN CONCAT(N'El SCBSDOS trae ', @sdos, N' líneas y el DAT tiene ', @dat, N' cuentas. ') ELSE N'' END,
                          CASE WHEN @perdidas > 0 THEN CONCAT(@perdidas, N' cuenta(s) de la base no quedaron en el DAT, ni en devolución, ni dadas de baja (', @ej, N').') ELSE N'' END);
        EXEC ops.sp_log @id_corrida, 'CUADRE CORRIDA', 'ERROR', @perdidas, @msg;
        THROW 50960, @msg, 1;
    END;
    SET @msg = CONCAT(N'Leídas ', ISNULL(@leidos, 0), N' = ', @layout, N' al layout + ', @excluidas, N' excluidas + ', ISNULL(@rechazados, 0), N' rechazadas',
                      N' · todas quedaron en el DAT, en devolución o de baja · SCBSDOS = DAT (', @dat, N')');
    EXEC ops.sp_log @id_corrida, 'CUADRE CORRIDA', 'OK', @dat, @msg;
END;
GO

/* ---------- 5. Archivos escritos contra lo generado ---------- */
/* Cuenta los renglones del archivo en disco (fines de línea). NULL si no se puede leer. */
CREATE OR ALTER PROCEDURE ops.sp_archivo_contar_lineas
    @ruta NVARCHAR(400),
    @n    INT OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET @n = NULL;
    DECLARE @sql NVARCHAR(MAX) = N'SELECT @n = CAST(DATALENGTH(r.BulkColumn) - DATALENGTH(REPLACE(CAST(r.BulkColumn AS VARCHAR(MAX)) COLLATE Latin1_General_BIN, CHAR(10), '''')) AS INT) '
                               + N'FROM OPENROWSET(BULK N''' + REPLACE(@ruta, N'''', N'''''') + N''', SINGLE_BLOB) AS r;';
    BEGIN TRY
        EXEC sp_executesql @sql, N'@n INT OUTPUT', @n = @n OUTPUT;
    END TRY
    BEGIN CATCH
        SET @n = NULL;
    END CATCH;
END;
GO

/* ---------- 6. Historial de parámetros y cambios directos al DAT ---------- */
IF OBJECT_ID('cfg.PARAMETRO_HISTORIAL') IS NULL
CREATE TABLE cfg.PARAMETRO_HISTORIAL (
    ID       INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_PARAMETRO_HISTORIAL PRIMARY KEY,
    FECHA    DATETIME2(0)   NOT NULL CONSTRAINT DF_PARAMETRO_HISTORIAL_FE DEFAULT SYSDATETIME(),
    CLIENTE  VARCHAR(10)    NOT NULL,
    CLAVE    VARCHAR(60)    NOT NULL,
    ANTES    NVARCHAR(4000) NULL,
    DESPUES  NVARCHAR(4000) NULL,
    OPERACION VARCHAR(10)   NOT NULL,          -- ALTA / CAMBIO / BAJA
    USUARIO  NVARCHAR(128)  NOT NULL CONSTRAINT DF_PARAMETRO_HISTORIAL_USR DEFAULT ORIGINAL_LOGIN(),
    APLICACION NVARCHAR(128) NULL CONSTRAINT DF_PARAMETRO_HISTORIAL_APP DEFAULT APP_NAME()
);
GO
/* La semilla borra y vuelve a cargar los parámetros: solo se anota si un valor cambió (no la recarga) */
CREATE OR ALTER TRIGGER cfg.tr_PARAMETRO_HISTORIAL ON cfg.PARAMETRO AFTER INSERT, UPDATE, DELETE
AS
BEGIN
    SET NOCOUNT ON;
    IF TRY_CONVERT(INT, SESSION_CONTEXT(N'SEMILLA')) = 1 RETURN;   -- la semilla anota ella misma lo que cambió (operación SEMILLA)
    INSERT INTO cfg.PARAMETRO_HISTORIAL (CLIENTE, CLAVE, ANTES, DESPUES, OPERACION)
    SELECT COALESCE(i.CLIENTE, d.CLIENTE), COALESCE(i.CLAVE, d.CLAVE), d.VALOR, i.VALOR,
           CASE WHEN d.CLAVE IS NULL THEN 'ALTA' WHEN i.CLAVE IS NULL THEN 'BAJA' ELSE 'CAMBIO' END
    FROM inserted i
    FULL JOIN deleted d ON d.CLIENTE = i.CLIENTE AND d.CLAVE = i.CLAVE
    WHERE ISNULL(i.VALOR, N'<<NULL>>') <> ISNULL(d.VALOR, N'<<NULL>>') OR i.CLAVE IS NULL OR d.CLAVE IS NULL;
END;
GO

IF OBJECT_ID('ops.DAT_CAMBIO_DIRECTO') IS NULL
CREATE TABLE ops.DAT_CAMBIO_DIRECTO (
    ID         INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_DAT_CAMBIO_DIRECTO PRIMARY KEY,
    FECHA      DATETIME2(0)   NOT NULL CONSTRAINT DF_DAT_CAMBIO_DIRECTO_FE DEFAULT SYSDATETIME(),
    OPERACION  VARCHAR(10)    NOT NULL,          -- INSERT / UPDATE / DELETE
    FILAS      INT            NOT NULL,
    COLUMNAS   NVARCHAR(2000) NULL,              -- columnas que se tocaron (UPDATE)
    RIESGOS    NVARCHAR(2000) NULL,              -- hasta 50 riesgos afectados (cambios a mano)
    ANTES      NVARCHAR(MAX)  NULL,              -- reservado (el detalle va en ops.DAT_CAMBIO_DETALLE)
    USUARIO    NVARCHAR(128)  NOT NULL CONSTRAINT DF_DAT_CAMBIO_DIRECTO_USR DEFAULT ORIGINAL_LOGIN(),
    APLICACION NVARCHAR(128)  NULL CONSTRAINT DF_DAT_CAMBIO_DIRECTO_APP DEFAULT APP_NAME(),
    EQUIPO     NVARCHAR(128)  NULL CONSTRAINT DF_DAT_CAMBIO_DIRECTO_HOST DEFAULT HOST_NAME()
);
GO
IF COL_LENGTH('ops.DAT_CAMBIO_DIRECTO', 'ORIGEN') IS NULL
    ALTER TABLE ops.DAT_CAMBIO_DIRECTO ADD ORIGEN VARCHAR(10) NULL,       -- MANUAL / CORRIDA / JOB
                                           ID_CORRIDA INT NULL,
                                           SENTENCIA NVARCHAR(4000) NULL,   -- lo que se ejecutó (sys.dm_exec_input_buffer)
                                           DETALLE INT NULL;                -- renglones anotados en ops.DAT_CAMBIO_DETALLE
GO
IF OBJECT_ID('ops.DAT_CAMBIO_DETALLE') IS NULL
CREATE TABLE ops.DAT_CAMBIO_DETALLE (
    ID         BIGINT IDENTITY(1,1) NOT NULL CONSTRAINT PK_DAT_CAMBIO_DETALLE PRIMARY KEY,
    ID_CAMBIO  INT            NOT NULL,          -- ops.DAT_CAMBIO_DIRECTO
    RIESGO     VARCHAR(35)    NULL,
    CAMPO      SYSNAME        NOT NULL,          -- columna, o *ALTA / *BAJA con el renglón completo
    ANTES      NVARCHAR(4000) NULL,
    DESPUES    NVARCHAR(4000) NULL,
    INDEX IX_DAT_CAMBIO_DETALLE (ID_CAMBIO),
    INDEX IX_DAT_CAMBIO_DETALLE_RIESGO (RIESGO)
);
GO
/* Log de cambios al DAT. Se puede editar el DAT a mano (los permisos se quedan), pero todo queda anotado:
     MANUAL   lo que no es una corrida ni el job (una sentencia en SSMS, la edición de la tabla, un script o un
              procedimiento corrido a mano): quién, desde qué programa y equipo, qué ejecutó, y por cada cuenta qué
              campo cambió con su valor anterior y el nuevo (ops.DAT_CAMBIO_DETALLE, hasta DAT_LOG_MAX_FILAS renglones
              por sentencia). Un alta o una baja guarda el renglón completo.
     CORRIDA  dentro de una corrida (ops.sp_corrida_iniciar ... finalizar): solo el resumen; el detalle ya está en
              la bitácora y en el respaldo del DAT de la corrida.
     JOB      lo que corre el job fuera de una corrida (arribo, blanqueo…): solo el resumen.
   Consulta:
     SELECT c.FECHA, c.USUARIO, c.OPERACION, d.RIESGO, d.CAMPO, d.ANTES, d.DESPUES, c.SENTENCIA
     FROM ops.DAT_CAMBIO_DIRECTO c JOIN ops.DAT_CAMBIO_DETALLE d ON d.ID_CAMBIO = c.ID ORDER BY c.ID DESC; */
CREATE OR ALTER TRIGGER dat.tr_DAT_486_CAMBIO_DIRECTO ON dat.DAT_486 AFTER INSERT, UPDATE, DELETE
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @op VARCHAR(10) = CASE WHEN EXISTS (SELECT 1 FROM inserted) AND EXISTS (SELECT 1 FROM deleted) THEN 'UPDATE'
                                   WHEN EXISTS (SELECT 1 FROM inserted) THEN 'INSERT' ELSE 'DELETE' END;
    DECLARE @n INT = (SELECT COUNT(*) FROM (SELECT RIESGO FROM inserted UNION SELECT RIESGO FROM deleted) x);
    IF @n = 0 RETURN;
    DECLARE @corr INT = TRY_CONVERT(INT, SESSION_CONTEXT(N'BANBAJ_CORRIDA')), @origen VARCHAR(10), @sent NVARCHAR(4000), @id INT,
            @max INT = ISNULL(TRY_CONVERT(INT, (SELECT VALOR FROM cfg.PARAMETRO WHERE CLIENTE = '486' AND CLAVE = 'DAT_LOG_MAX_FILAS')), 5000),
            @cols NVARCHAR(2000) = NULL, @cu VARBINARY(128) = COLUMNS_UPDATED(), @det INT = 0;
    SET @origen = CASE WHEN @corr IS NOT NULL THEN 'CORRIDA'
                       WHEN CAST(SESSION_CONTEXT(N'BANBAJ_ORIGEN') AS VARCHAR(10)) = 'JOB' OR APP_NAME() LIKE 'SQLAgent%' THEN 'JOB'
                       ELSE 'MANUAL' END;
    IF @op = 'UPDATE'
        SELECT @cols = STRING_AGG(CAST(c.name AS NVARCHAR(MAX)), N', ') WITHIN GROUP (ORDER BY c.column_id)
        FROM sys.columns c
        WHERE c.object_id = OBJECT_ID('dat.DAT_486')
          AND SUBSTRING(@cu, (c.column_id - 1) / 8 + 1, 1) & POWER(2, (c.column_id - 1) % 8) > 0;
    IF @origen = 'MANUAL'
        SELECT @sent = LEFT(event_info, 4000) FROM sys.dm_exec_input_buffer(@@SPID, NULL);
    INSERT INTO ops.DAT_CAMBIO_DIRECTO (OPERACION, FILAS, COLUMNAS, RIESGOS, ORIGEN, ID_CORRIDA, SENTENCIA)
    SELECT @op, @n, LEFT(@cols, 2000),
           CASE WHEN @origen = 'MANUAL' THEN LEFT((SELECT STRING_AGG(CAST(RIESGO AS NVARCHAR(MAX)), N', ')
                                                  FROM (SELECT TOP (50) RIESGO FROM (SELECT RIESGO FROM inserted UNION SELECT RIESGO FROM deleted) z ORDER BY RIESGO) y), 2000) END,
           @origen, @corr, @sent;
    SET @id = SCOPE_IDENTITY();
    IF @origen <> 'MANUAL' OR @max <= 0 RETURN;

    /* Campo por campo: valor anterior y nuevo de cada cuenta que se modificó */
    INSERT INTO ops.DAT_CAMBIO_DETALLE (ID_CAMBIO, RIESGO, CAMPO, ANTES, DESPUES)
    SELECT TOP (@max) @id, x.RIESGO, k.[key], LEFT(a.[value], 4000), LEFT(k.[value], 4000)
    FROM (SELECT i.RIESGO, (SELECT i.* FOR JSON PATH, WITHOUT_ARRAY_WRAPPER, INCLUDE_NULL_VALUES) AS JI,
                           (SELECT d.* FOR JSON PATH, WITHOUT_ARRAY_WRAPPER, INCLUDE_NULL_VALUES) AS JD
          FROM inserted i JOIN deleted d ON d.RIESGO = i.RIESGO) x
    CROSS APPLY OPENJSON(x.JI) k
    CROSS APPLY OPENJSON(x.JD) a
    WHERE a.[key] = k.[key]
      AND (k.[value] <> a.[value] OR (k.[value] IS NULL AND a.[value] IS NOT NULL) OR (k.[value] IS NOT NULL AND a.[value] IS NULL));
    SET @det = @@ROWCOUNT;
    /* Altas y bajas (también un cambio de RIESGO): el renglón completo */
    IF @det < @max
    BEGIN
        INSERT INTO ops.DAT_CAMBIO_DETALLE (ID_CAMBIO, RIESGO, CAMPO, ANTES, DESPUES)
        SELECT TOP (@max - @det) @id, i.RIESGO, N'*ALTA', NULL, LEFT((SELECT i.* FOR JSON PATH, WITHOUT_ARRAY_WRAPPER), 4000)
        FROM inserted i WHERE NOT EXISTS (SELECT 1 FROM deleted d WHERE d.RIESGO = i.RIESGO);
        SET @det += @@ROWCOUNT;
    END;
    IF @det < @max
    BEGIN
        INSERT INTO ops.DAT_CAMBIO_DETALLE (ID_CAMBIO, RIESGO, CAMPO, ANTES, DESPUES)
        SELECT TOP (@max - @det) @id, d.RIESGO, N'*BAJA', LEFT((SELECT d.* FOR JSON PATH, WITHOUT_ARRAY_WRAPPER), 4000), NULL
        FROM deleted d WHERE NOT EXISTS (SELECT 1 FROM inserted i WHERE i.RIESGO = d.RIESGO);
        SET @det += @@ROWCOUNT;
    END;
    UPDATE ops.DAT_CAMBIO_DIRECTO SET DETALLE = @det WHERE ID = @id;
END;
GO

/* ---------- 7. Verificación de lo que se actualizó en CYBER ---------- */
/* Valor de campo='valor' dentro de una sentencia (sin distinguir mayúsculas); NULL si el campo no está */
CREATE OR ALTER FUNCTION ops.fn_sql_valor (@sentencia NVARCHAR(4000), @campo VARCHAR(40))
RETURNS NVARCHAR(4000)
AS
BEGIN
    DECLARE @t NVARCHAR(4000) = N' ' + @sentencia, @p INT, @f INT;
    SET @p = PATINDEX(N'%[^a-z0-9_]' + LOWER(@campo) + N'=''%', LOWER(@t) COLLATE Latin1_General_BIN);
    IF @p = 0 RETURN NULL;
    SET @p += LEN(@campo) + 3;                      -- separador + campo + ='
    SET @f = CHARINDEX(N'''', @t + N'''', @p);
    RETURN SUBSTRING(@t, @p, @f - @p);
END;
GO
IF OBJECT_ID('stg.CYBER_VERIFICA') IS NULL
CREATE TABLE stg.CYBER_VERIFICA (
    CUENTA2   VARCHAR(30)   NOT NULL,
    DMCURBAL  NVARCHAR(40)  NULL,
    DMAMTDLQ  NVARCHAR(40)  NULL,
    DMBPHONE  NVARCHAR(60)  NULL,
    U1PAGMIN  NVARCHAR(40)  NULL,
    U1ARCOD1  NVARCHAR(60)  NULL,
    DMSTATUS  NVARCHAR(20)  NULL
);
GO
/* Baja de CYBER cómo quedaron las cuentas y lo compara con lo que se mandó en los scripts que ya se ejecutaron:
     ACT_SALDOS   DMCURBAL (saldo) y dmbphone (segmento)      ACT_VENCIDO  dmamtdlq
     ACT_PAGMIN   u1pagmin                                    ACT_PVS_REE  u1arcod1 (PVS)
     RETIRO       dmstatus = DMSTATUS_RETIRO
   Importes como número (000000001234.50 = 1234.5). Una cuenta que ya no está activa en CYBER no cuenta como falla (se informa).
   Si algo no quedó: hallazgo con ejemplos y cómo correr el script a mano; se vuelve a verificar con el mismo procedimiento.
     EXEC ops.sp_cyber_verificar <corrida>;                          -- los scripts ya ejecutados de la corrida
     EXEC ops.sp_cyber_verificar <corrida>, @scripts = 'RETIRO';
   @sin_bajar = 1: usa lo que ya está en stg.CYBER_VERIFICA (pruebas). */
CREATE OR ALTER PROCEDURE ops.sp_cyber_verificar
    @id_corrida INT,
    @scripts    NVARCHAR(400) = NULL,
    @sin_bajar  BIT = 0,
    @resultado  NVARCHAR(400) = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @cliente VARCHAR(10), @srv SYSNAME, @q NVARCHAR(MAX), @sql NVARCHAR(MAX), @msg NVARCHAR(4000), @acc NVARCHAR(4000),
            @tabla NVARCHAR(MAX), @carpeta NVARCHAR(400), @mal INT = 0, @total INT = 0,
            @lista NVARCHAR(MAX), @desde INT = 0;
    SELECT @cliente = CLIENTE FROM ops.CORRIDA WHERE ID_CORRIDA = @id_corrida;
    IF @cliente IS NULL THROW 50970, 'No existe la corrida.', 1;
    SET @srv = ISNULL(cfg.fn_param(@cliente, 'CYBER_LINKED_SERVER'), 'CYBER');

    /* Scripts a revisar: los indicados o los que la bitácora tiene ejecutados OK */
    SELECT v.SCRIPT INTO #s
    FROM (VALUES ('ACT_SALDOS'), ('ACT_VENCIDO'), ('ACT_PAGMIN'), ('ACT_PVS_REE'), ('RETIRO')) v(SCRIPT)
    WHERE EXISTS (SELECT 1 FROM ops.CYBER_SCRIPT c WHERE c.ID_CORRIDA = @id_corrida AND c.SCRIPT = v.SCRIPT)
      AND ((@scripts IS NOT NULL AND v.SCRIPT IN (SELECT UPPER(LTRIM(RTRIM(value))) FROM STRING_SPLIT(@scripts, N',')))
           OR (@scripts IS NULL AND EXISTS (SELECT 1 FROM ops.BITACORA b WHERE b.ID_CORRIDA = @id_corrida AND b.ESTATUS = 'OK'
                                              AND b.PASO = CASE WHEN v.SCRIPT = 'RETIRO' THEN 'RETIRO CYBER' ELSE 'ACT CYBER ' + v.SCRIPT END)));

    /* Lo que se mandó: se lee de las propias sentencias de ops.CYBER_SCRIPT (campo='valor' ... cuenta='...') */
    CREATE TABLE #esp (SCRIPT VARCHAR(40), CUENTA2 VARCHAR(30), CAMPO VARCHAR(20), VALOR NVARCHAR(60), NUMERICO BIT);
    INSERT INTO #esp (SCRIPT, CUENTA2, CAMPO, VALOR, NUMERICO)
    SELECT c.SCRIPT, LEFT(ops.fn_sql_valor(c.SENTENCIA, m.LLAVE), 30), m.CAMPO, LEFT(ops.fn_sql_valor(c.SENTENCIA, m.CAMPO), 60), m.NUMERICO
    FROM ops.CYBER_SCRIPT c
    JOIN #s s ON s.SCRIPT = c.SCRIPT
    JOIN (VALUES ('ACT_SALDOS', 'DMCURBAL', 'DMACCT', 1), ('ACT_SALDOS', 'DMBPHONE', 'DMACCT', 0),
                 ('ACT_VENCIDO', 'DMAMTDLQ', 'DMACCT', 1), ('ACT_PAGMIN', 'U1PAGMIN', 'U1ACCT', 1),
                 ('ACT_PVS_REE', 'U1ARCOD1', 'U1ACCT', 0), ('RETIRO', 'DMSTATUS', 'DMACCT', 0)) m(SCRIPT, CAMPO, LLAVE, NUMERICO)
      ON m.SCRIPT = c.SCRIPT
    WHERE c.ID_CORRIDA = @id_corrida AND LOWER(c.SENTENCIA) LIKE N'update %'
      AND ops.fn_sql_valor(c.SENTENCIA, m.CAMPO) IS NOT NULL AND ops.fn_sql_valor(c.SENTENCIA, m.LLAVE) IS NOT NULL;

    IF NOT EXISTS (SELECT 1 FROM #esp)
    BEGIN
        SET @resultado = N'NADA QUE VERIFICAR';
        RETURN;
    END;
    IF @sin_bajar = 0 AND ops.fn_corrida_sin_cyber(@id_corrida) = 1
    BEGIN
        SET @resultado = N'NO SE VERIFICA (corrida sin CYBER: los scripts no se ejecutaron en CYBER)';
        RETURN;
    END;
    IF @sin_bajar = 0 AND ISNULL(cfg.fn_param(@cliente, 'CYBER_SOLO_LECTURA'), '0') = '1'
    BEGIN
        SET @resultado = N'NO SE VERIFICA (CYBER_SOLO_LECTURA = 1: los scripts no se ejecutaron en CYBER)';
        RETURN;
    END;

    /* Cómo quedó en CYBER */
    IF @sin_bajar = 0
    BEGIN
        IF NOT EXISTS (SELECT 1 FROM sys.servers WHERE name = @srv)
        BEGIN
            SET @msg = CONCAT(N'No existe el servidor vinculado ', @srv, N'; no se puede verificar CYBER.');
            THROW 50971, @msg, 1;
        END;
        TRUNCATE TABLE stg.CYBER_VERIFICA;
        SET @q = N'select d.DMACCT, to_char(d.DMCURBAL), to_char(d.DMAMTDLQ), d.DMBPHONE, to_char(u.U1PAGMIN), u.U1ARCOD1, d.DMSTATUS '
               + N'from RCVRY.delqmst d left join RCVRY.uda1 u on u.U1ACCT = d.DMACCT where d.DMACCTG = ''1'' ';
        /* Actualización: todas las cuentas activas del cliente de una vez */
        IF EXISTS (SELECT 1 FROM #esp WHERE SCRIPT <> 'RETIRO')
        BEGIN
            SET @sql = N'INSERT INTO stg.CYBER_VERIFICA EXEC (N''' + REPLACE(@q + N'and d.DMCOMPANY = ''' + @cliente + N''' and d.DMSTATUS is null', N'''', N'''''')
                     + N''') AT ' + QUOTENAME(@srv) + N';';
            EXEC (@sql);
        END;
        /* Retiro: por lista de cuentas (ya no están activas), de 300 en 300 */
        SELECT CUENTA2, ROW_NUMBER() OVER (ORDER BY CUENTA2) AS N INTO #ret FROM (SELECT DISTINCT CUENTA2 FROM #esp WHERE SCRIPT = 'RETIRO') r;
        WHILE EXISTS (SELECT 1 FROM #ret WHERE N > @desde)
        BEGIN
            SET @lista = (SELECT STRING_AGG(CAST(N'''' + REPLACE(CUENTA2, N'''', N'''''') + N'''' AS NVARCHAR(MAX)), N',') FROM #ret WHERE N > @desde AND N <= @desde + 300);
            SET @sql = N'INSERT INTO stg.CYBER_VERIFICA EXEC (N''' + REPLACE(@q + N'and d.DMACCT in (' + @lista + N')', N'''', N'''''')
                     + N''') AT ' + QUOTENAME(@srv) + N';';
            EXEC (@sql);
            SET @desde += 300;
        END;
    END;

    /* Comparación */
    SELECT e.SCRIPT, e.CUENTA2, e.CAMPO, LTRIM(RTRIM(e.VALOR)) AS MANDADO, LTRIM(RTRIM(v.VALOR)) AS EN_CYBER,
           CASE WHEN v.CUENTA2 IS NULL THEN 1 ELSE 0 END AS NO_ESTA,
           CASE WHEN v.CUENTA2 IS NULL THEN CASE WHEN e.SCRIPT = 'RETIRO' THEN 1 ELSE 0 END
                WHEN e.NUMERICO = 1 THEN CASE WHEN ISNULL(TRY_CONVERT(DECIMAL(18,2), LTRIM(RTRIM(v.VALOR))), -999999999.99)
                                                 = ISNULL(TRY_CONVERT(DECIMAL(18,2), LTRIM(RTRIM(e.VALOR))), -999999999.99) THEN 0 ELSE 1 END
                WHEN ISNULL(LTRIM(RTRIM(v.VALOR)), N'') = ISNULL(LTRIM(RTRIM(e.VALOR)), N'') THEN 0 ELSE 1 END AS MAL
    INTO #cmp
    FROM #esp e
    OUTER APPLY (SELECT TOP (1) c.CUENTA2,
                        CASE e.CAMPO WHEN 'DMCURBAL' THEN c.DMCURBAL WHEN 'DMAMTDLQ' THEN c.DMAMTDLQ WHEN 'DMBPHONE' THEN c.DMBPHONE
                                     WHEN 'U1PAGMIN' THEN c.U1PAGMIN WHEN 'U1ARCOD1' THEN c.U1ARCOD1 WHEN 'DMSTATUS' THEN c.DMSTATUS END AS VALOR
                 FROM stg.CYBER_VERIFICA c WHERE c.CUENTA2 = e.CUENTA2) v;
    SELECT SCRIPT, COUNT(DISTINCT CUENTA2) AS CUENTAS, COUNT(DISTINCT CASE WHEN MAL = 1 THEN CUENTA2 END) AS SIN_APLICAR,
           COUNT(DISTINCT CASE WHEN NO_ESTA = 1 AND SCRIPT <> 'RETIRO' THEN CUENTA2 END) AS NO_ACTIVAS
    INTO #res FROM #cmp GROUP BY SCRIPT;
    SELECT @mal = SUM(SIN_APLICAR), @total = SUM(CUENTAS) FROM #res;
    SET @msg = (SELECT STRING_AGG(CONCAT(SCRIPT, N': ', CUENTAS - SIN_APLICAR - NO_ACTIVAS, N' de ', CUENTAS, N' bien',
                                         CASE WHEN SIN_APLICAR > 0 THEN CONCAT(N', ', SIN_APLICAR, N' SIN APLICAR') ELSE N'' END,
                                         CASE WHEN NO_ACTIVAS > 0 THEN CONCAT(N', ', NO_ACTIVAS, N' ya no activas en CYBER') ELSE N'' END), N' · ')
                       WITHIN GROUP (ORDER BY SCRIPT) FROM #res);
    IF @mal = 0
    BEGIN
        EXEC ops.sp_log @id_corrida, 'CYBER VERIFICADO', 'OK', @total, @msg;
        SET @resultado = N'CYBER VERIFICADO';
        RETURN;
    END;

    EXEC ops.sp_log @id_corrida, 'CYBER VERIFICADO', 'AVISO', @mal, @msg;
    SET @carpeta = ISNULL(cfg.fn_param(@cliente, 'RUTA_SALIDA'), N'');
    IF @carpeta <> N'' AND RIGHT(@carpeta, 1) <> N'\' SET @carpeta += N'\';
    SET @carpeta = CONCAT(@carpeta, (SELECT CONVERT(CHAR(8), FECHA_PROCESO, 112) FROM ops.CORRIDA WHERE ID_CORRIDA = @id_corrida), N'_corrida', @id_corrida, N'\cyber\');
    SET @tabla = (SELECT r.SCRIPT AS [Script], r.CUENTAS AS [Cuentas], r.SIN_APLICAR AS [Sin aplicar],
                         ISNULL((SELECT STRING_AGG(CAST(CONCAT(c.CUENTA2, N' ', c.CAMPO, N': mandado ', c.MANDADO, N' / en CYBER ', ISNULL(c.EN_CYBER, N'—')) AS NVARCHAR(MAX)), N'; ')
                                 FROM (SELECT TOP (5) * FROM #cmp c2 WHERE c2.SCRIPT = r.SCRIPT AND c2.MAL = 1 ORDER BY c2.CUENTA2) c), N'') AS [Ejemplos]
                  FROM #res r WHERE r.SIN_APLICAR > 0 ORDER BY r.SCRIPT FOR JSON PATH);
    SET @acc = CONCAT(N'Correr a mano en CYBER: ', (SELECT STRING_AGG(CONCAT(SCRIPT, N'.sql'), N', ') FROM #res WHERE SIN_APLICAR > 0),
                      N' de la carpeta ', @carpeta, N' (o desde Banbaj: ',
                      (SELECT STRING_AGG(CONCAT(N'EXEC ops.sp_cyber_ejecutar ', @id_corrida, N', ''', SCRIPT, N''';'), N' ') FROM #res WHERE SIN_APLICAR > 0),
                      N'). Después volver a verificar: EXEC ops.sp_cyber_verificar ', @id_corrida, N';');
    BEGIN TRY
        EXEC mail.sp_hallazgo @id_corrida, N'Actualización en CYBER sin aplicar', @msg, @acc, @tabla;
    END TRY
    BEGIN CATCH
    END CATCH;
    SET @resultado = LEFT(CONCAT(N'CYBER SIN APLICAR: ', @msg), 400);
END;
GO
