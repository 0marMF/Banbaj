USE [BNABAJ_486];   -- base del 486 (si la instalas con otro nombre, cámbialo aquí)
GO
/* =====================================================================
   Banbaj · 56 Reportes a Operación (antes dat486.prg)
   ---------------------------------------------------------------------
   Al terminar cada asignación y cada actualización se mandan a Operación
   tres reportes, en un ZIP con contraseña:
     DAT_OPERACION     dat_<MMDDAAAA>_<HHMMSS>.csv        (antes dat_….xls,  baja1.sql)
     TEL_OPERACION     TELEFONOS<MMDDAAAA>_<HHMMSS>.csv   (antes TELEFONOS….xls, phone.sql)
     CORREO_OPERACION  CORREO<MMDDAAAA>_<HHMMSS>.csv      (antes CORREO….xls, correo.sql)
   ZIP: dat_BANJIO_<MMDDAAAA>_<HHMMSS>.zip, con la contraseña de agenda.dbo.contra
   del 192.168.50.53 (cartera BAJIO, primeros 8 caracteres), como hoy.

   Lo que tiene Banbaj sale de su base (DAT, teléfonos y correos de la última
   asignación); lo que solo tiene CYBER (gestión, abandono, último SMS y correo,
   fecha de alta del teléfono) se baja de CYBER en ese momento. Las columnas y
   su origen están en cfg.SALIDA (archivos de PROCESO 'REPORTE').

   ops.sp_reportes_operacion @id_corrida      genera, escribe, arma el ZIP y lo manda
   ops.sp_reporte_clave_zip  @cliente, @clave contraseña del ZIP (192.168.50.53)
   ops.sp_reporte_bajar_cyber @id_corrida     baja de CYBER lo que solo tiene CYBER
   ===================================================================== */
SET NOCOUNT ON;
GO

/* Corrida de asignación de donde salen los teléfonos y correos (cada asignación lleva la remesa completa):
   la misma si es asignación, si no la última asignación OK con teléfonos */
CREATE OR ALTER FUNCTION ops.fn_reporte_corrida_asig (@id_corrida INT)
RETURNS INT
AS
BEGIN
    DECLARE @cli VARCHAR(10), @proc VARCHAR(10);
    SELECT @cli = CLIENTE, @proc = PROCESO FROM ops.CORRIDA WHERE ID_CORRIDA = @id_corrida;
    IF @proc = 'ASIG' AND EXISTS (SELECT 1 FROM ops.TELEFONO WHERE ID_CORRIDA = @id_corrida) RETURN @id_corrida;
    RETURN (SELECT MAX(c.ID_CORRIDA) FROM ops.CORRIDA c
            WHERE c.CLIENTE = @cli AND c.PROCESO = 'ASIG' AND c.ESTATUS = 'OK' AND c.ID_CORRIDA <= @id_corrida
              AND EXISTS (SELECT 1 FROM ops.TELEFONO t WHERE t.ID_CORRIDA = c.ID_CORRIDA));
END;
GO

/* Contraseña del ZIP: como dat486.prg, de agenda.dbo.contra del 192.168.50.53 (servidor vinculado TELBAJ_LINKED_SERVER, credencial CYBER_SQL).
   Parámetros: REPORTE_CLAVE_SERVIDOR (vacío = TELBAJ_LINKED_SERVER), REPORTE_CLAVE_TABLA (agenda.dbo.contra), REPORTE_CLAVE_CARTERA (BAJIO).
   Prueba: si existe #reporte_clave (CLAVE) se usa en lugar de consultar el servidor. */
CREATE OR ALTER PROCEDURE ops.sp_reporte_clave_zip
    @cliente VARCHAR(10),
    @clave   NVARCHAR(256) OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET @clave = NULL;
    DECLARE @srv SYSNAME = COALESCE(NULLIF(LTRIM(RTRIM(cfg.fn_param(@cliente, 'REPORTE_CLAVE_SERVIDOR'))), N''),
                                    NULLIF(LTRIM(RTRIM(cfg.fn_param(@cliente, 'TELBAJ_LINKED_SERVER'))), N''), N'192.168.50.53'),
            @tabla NVARCHAR(200) = ISNULL(NULLIF(LTRIM(RTRIM(cfg.fn_param(@cliente, 'REPORTE_CLAVE_TABLA'))), N''), N'agenda.dbo.contra'),
            @cartera NVARCHAR(50) = ISNULL(NULLIF(LTRIM(RTRIM(cfg.fn_param(@cliente, 'REPORTE_CLAVE_CARTERA'))), N''), N'BAJIO'),
            @sql NVARCHAR(MAX), @n INT, @msg NVARCHAR(1000);
    IF OBJECT_ID('tempdb..#reporte_clave') IS NOT NULL
        SELECT TOP (1) @clave = LTRIM(RTRIM(SUBSTRING(CLAVE, 1, 8))), @n = 1 FROM #reporte_clave;
    ELSE
    BEGIN
        IF @tabla LIKE N'%[^A-Za-z0-9_.]%' OR (LEN(@tabla) - LEN(REPLACE(@tabla, N'.', N''))) <> 2
            THROW 50560, 'REPORTE_CLAVE_TABLA debe ser base.esquema.tabla (ej. agenda.dbo.contra).', 1;
        IF NOT EXISTS (SELECT 1 FROM sys.servers WHERE name = @srv)
        BEGIN
            SET @msg = CONCAT(N'No existe el servidor vinculado ', @srv, N' para leer la contraseña del ZIP (EXEC cfg.sp_telbaj_conectar crea el del 192.168.50.53).');
            THROW 50561, @msg, 1;
        END;
        SET @sql = N'SELECT @n = COUNT(*), @c = MAX(LTRIM(RTRIM(SUBSTRING(contra, 1, 8)))) FROM ' + QUOTENAME(@srv) + N'.'
                 + QUOTENAME(PARSENAME(@tabla, 3)) + N'.' + QUOTENAME(PARSENAME(@tabla, 2)) + N'.' + QUOTENAME(PARSENAME(@tabla, 1)) + N' WHERE cartera = @cartera;';
        EXEC sp_executesql @sql, N'@cartera NVARCHAR(50), @n INT OUTPUT, @c NVARCHAR(256) OUTPUT', @cartera = @cartera, @n = @n OUTPUT, @c = @clave OUTPUT;
    END;
    IF NULLIF(@clave, N'') IS NULL
    BEGIN
        SET @msg = CONCAT(N'No se encontró la contraseña del ZIP (', @tabla, N' en ', @srv, N', cartera = ''', @cartera, N''').');
        THROW 50562, @msg, 1;
    END;
    IF @n > 1
        PRINT CONCAT('Aviso: ', @tabla, ' tiene ', @n, ' renglones de la cartera ', @cartera, '; se toma uno.');
END;
GO

/* Lo que solo tiene CYBER, al momento: gestión (RPT_DAT_486_1), último SMS y correo (ACTFIL, como phone.sql) y fecha de alta de PHONE */
CREATE OR ALTER PROCEDURE ops.sp_reporte_bajar_cyber
    @id_corrida INT
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @cliente VARCHAR(10) = (SELECT CLIENTE FROM ops.CORRIDA WHERE ID_CORRIDA = @id_corrida);
    DECLARE @srv SYSNAME = ISNULL(NULLIF(cfg.fn_param(@cliente, 'CYBER_LINKED_SERVER'), N''), N'CYBER'),
            @tab_r NVARCHAR(128) = ISNULL(NULLIF(LTRIM(RTRIM(cfg.fn_param(@cliente, 'CYBER_TABLA_ABANDONO'))), N''), N'RCVRY.RPT_DAT_486_1'),
            @q NVARCHAR(MAX), @sql NVARCHAR(MAX), @msg NVARCHAR(1000);
    IF @tab_r LIKE N'%[^A-Za-z0-9_.]%' THROW 50563, 'CYBER_TABLA_ABANDONO con caracteres inválidos.', 1;
    IF @cliente LIKE '%[^0-9A-Za-z]%' THROW 50564, 'Cliente inválido.', 1;
    IF NOT EXISTS (SELECT 1 FROM sys.servers WHERE name = @srv)
    BEGIN
        SET @msg = CONCAT(N'No existe el servidor vinculado ', @srv, N'.');
        THROW 50565, @msg, 1;
    END;
    TRUNCATE TABLE stg.CYBER_RPT_DAT; TRUNCATE TABLE stg.CYBER_ACTFIL_REP; TRUNCATE TABLE stg.CYBER_PHONE_ALTA;

    SET @q = N'select CUENTA, to_char(GRUPO), to_char(ESTATUS), to_char(FE_ULT_SR, ''MM/DD/YYYY''), to_char(ULT_CA_SR), to_char(ULT_CR_SR), to_char(ABAN_SR), '
           + N'to_char(FE_ULT_CR, ''MM/DD/YYYY''), to_char(ABAN_CR), to_char(tel1), to_char(tel2), to_char(tel3), to_char(fe_pp), '
           + N'to_char(ULT_VISITA), to_char(ULT_CARTA), to_char(ULT_SMS), to_char(ULT_DISCA), to_char(ULT_MAIL), to_char(SEG_CICLO), to_char(CLASIFICA), '
           + N'to_char(sub_pro), to_char(ult_herra), to_char(CONT_VISITA), to_char(CONT_CARTA), to_char(CONT_SMS), to_char(CONT_DIS), to_char(CONT_MAIL), '
           + N'to_char(ETIQUETA_5), to_char(Ctn_Ls), to_char(Ctn_Le), to_char(etiqueta10) from ' + @tab_r;
    SET @sql = N'INSERT INTO stg.CYBER_RPT_DAT EXEC (N''' + REPLACE(@q, N'''', N'''''') + N''') AT ' + QUOTENAME(@srv) + N';';
    EXEC (@sql);

    SET @q = N'select ACACCT, to_char(max(case when acrccode = ''SM'' then acactdte end), ''DD/MM/RR''), to_char(max(case when acrccode = ''EM'' then acactdte end), ''DD/MM/RR'') '
           + N'from RCVRY.actfil where acacctg = ''1'' and ACACCODE = ''HR'' and acrccode in (''SM'', ''EM'') '
           + N'and ACACCT in (select DMACCT from RCVRY.DELQMST where DMACCTG = ''1'' and DMCOMPANY = ''' + @cliente + N''' and DMSTATUS is null) group by ACACCT';
    SET @sql = N'INSERT INTO stg.CYBER_ACTFIL_REP (CUENTA, FE_SMS, FE_EMAIL) EXEC (N''' + REPLACE(@q, N'''', N'''''') + N''') AT ' + QUOTENAME(@srv) + N';';
    EXEC (@sql);

    SET @q = N'select phacct, phareacode, phphone, to_char(min(phdate), ''DD/MM/RR'') from RCVRY.PHONE '
           + N'where phacctg = ''1'' and phstatus = ''A'' and phacct like ''' + @cliente + N'-%'' group by phacct, phareacode, phphone';
    SET @sql = N'INSERT INTO stg.CYBER_PHONE_ALTA (CUENTA, AREA, TELEFONO, FE_ALTA) EXEC (N''' + REPLACE(@q, N'''', N'''''') + N''') AT ' + QUOTENAME(@srv) + N';';
    EXEC (@sql);

    /* Una fila por cuenta (si RPT_DAT_486_1 trae repetidas, se queda una) */
    ;WITH x AS (SELECT ROW_NUMBER() OVER (PARTITION BY CUENTA ORDER BY (SELECT NULL)) AS RN FROM stg.CYBER_RPT_DAT) DELETE FROM x WHERE RN > 1;
    SET @msg = CONCAT(N'De CYBER: ', (SELECT COUNT(*) FROM stg.CYBER_RPT_DAT), N' cuentas de ', @tab_r, N' · ',
                      (SELECT COUNT(*) FROM stg.CYBER_ACTFIL_REP), N' con SMS o correo en ACTFIL · ', (SELECT COUNT(*) FROM stg.CYBER_PHONE_ALTA), N' teléfonos activos en PHONE');
    EXEC ops.sp_log @id_corrida, 'REPORTES CYBER', 'OK', NULL, @msg;
END;
GO

CREATE OR ALTER PROCEDURE ops.sp_reportes_operacion
    @id_corrida INT,
    @enviar     BIT = 1,        -- 0 = genera y escribe el ZIP, sin correo
    @sin_cyber  BIT = 0         -- 1 = no baja de CYBER (las columnas de CYBER salen como quedó la última bajada)
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @cliente VARCHAR(10), @proceso VARCHAR(10), @fecha DATE, @msg NVARCHAR(2000), @lista NVARCHAR(400), @clave NVARCHAR(256),
            @zip NVARCHAR(400), @asig INT, @n_dat INT, @n_tel INT, @n_cor INT, @json NVARCHAR(MAX), @archivo VARCHAR(50);
    SELECT @cliente = CLIENTE, @proceso = PROCESO, @fecha = FECHA_PROCESO FROM ops.CORRIDA WHERE ID_CORRIDA = @id_corrida;
    IF @cliente IS NULL THROW 50566, 'La corrida no existe.', 1;
    IF ISNULL(cfg.fn_param(@cliente, 'REPORTES_OPERACION'), '1') <> '1' RETURN;

    SET @lista = (SELECT STRING_AGG(CAST(ARCHIVO AS NVARCHAR(MAX)), N',') WITHIN GROUP (ORDER BY ORDEN)
                  FROM cfg.SALIDA_ARCHIVO WHERE CLIENTE = @cliente AND PROCESO = 'REPORTE' AND ACTIVO = 1);
    IF @lista IS NULL RETURN;
    SET @asig = ops.fn_reporte_corrida_asig(@id_corrida);

    /* 1. Lo que solo tiene CYBER, al momento */
    IF @sin_cyber = 0
    BEGIN
        BEGIN TRY
            EXEC ops.sp_reporte_bajar_cyber @id_corrida;
        END TRY
        BEGIN CATCH
            SET @msg = CONCAT(N'No se pudo bajar de CYBER la gestión (', ERROR_MESSAGE(), N'): las columnas de CYBER salen con la última bajada o vacías.');
            EXEC ops.sp_log @id_corrida, 'REPORTES CYBER', 'AVISO', NULL, @msg;
        END CATCH;
    END;

    /* 2. Líneas de los tres reportes */
    DECLARE r CURSOR LOCAL FAST_FORWARD FOR SELECT LTRIM(RTRIM(value)) FROM STRING_SPLIT(@lista, N',');
    OPEN r; FETCH NEXT FROM r INTO @archivo;
    WHILE @@FETCH_STATUS = 0
    BEGIN
        EXEC ops.sp_generar_salida @id_corrida, @archivo;
        FETCH NEXT FROM r INTO @archivo;
    END;
    CLOSE r; DEALLOCATE r;
    SELECT @n_dat = SUM(CASE WHEN ARCHIVO = 'DAT_OPERACION' THEN 1 ELSE 0 END), @n_tel = SUM(CASE WHEN ARCHIVO = 'TEL_OPERACION' THEN 1 ELSE 0 END),
           @n_cor = SUM(CASE WHEN ARCHIVO = 'CORREO_OPERACION' THEN 1 ELSE 0 END)
    FROM ops.SALIDA_LINEA WHERE ID_CORRIDA = @id_corrida AND ARCHIVO IN ('DAT_OPERACION', 'TEL_OPERACION', 'CORREO_OPERACION');

    /* 3. Archivos, ZIP con contraseña y correo */
    IF ISNULL(cfg.fn_param(@cliente, 'EXPORTAR_AUTOMATICO'), '0') <> '1'
    BEGIN
        SET @msg = CONCAT(N'Reportes generados (DAT ', ISNULL(@n_dat, 0), N', teléfonos ', ISNULL(@n_tel, 0), N', correos ', ISNULL(@n_cor, 0),
                          N'; teléfonos y correos de la asignación ', @asig, N'). No se escriben porque EXPORTAR_AUTOMATICO = 0: EXEC ops.sp_reportes_operacion ', @id_corrida, N';');
        EXEC ops.sp_log @id_corrida, 'REPORTES OPERACION', 'AVISO', NULL, @msg;
        RETURN;
    END;
    EXEC ops.sp_reporte_clave_zip @cliente, @clave OUTPUT;
    EXEC ops.sp_exportar_salidas @id_corrida, @solo = @lista, @sin_scripts = 1, @zip = @lista,
         @zip_nombre = N'dat_BANJIO_{MMDDAAAA}_{HHMMSS}', @zip_clave = @clave, @zip_ruta_out = @zip OUTPUT;
    IF @zip IS NULL THROW 50567, 'No se armó el ZIP de los reportes.', 1;
    IF @enviar = 1
    BEGIN
        SET @json = (SELECT CONVERT(CHAR(10), @fecha, 103) AS FECHA, IIF(@proceso = 'ASIG', N'asignación', N'actualización') AS PROCESO,
                            CAST(@id_corrida AS NVARCHAR(10)) AS CORRIDA, CAST(ISNULL(@n_dat, 0) AS NVARCHAR(10)) AS CUENTAS,
                            CAST(ISNULL(@n_tel, 0) AS NVARCHAR(10)) AS TELEFONOS, CAST(ISNULL(@n_cor, 0) AS NVARCHAR(10)) AS CORREOS
                     FOR JSON PATH, WITHOUT_ARRAY_WRAPPER);
        EXEC mail.sp_enviar @plantilla = 'REPORTES_OPERACION_486', @id_corrida = @id_corrida, @valores = @json, @adjuntos = @zip;
    END;
    SET @msg = CONCAT(N'DAT ', ISNULL(@n_dat, 0), N' cuentas · teléfonos ', ISNULL(@n_tel, 0), N' · correos ', ISNULL(@n_cor, 0),
                      N' (de la asignación ', @asig, N') · ZIP: ', @zip, IIF(@enviar = 1, N' · enviado a Operación', N' · sin correo'));
    SET @n_dat = ISNULL(@n_dat, 0);
    EXEC ops.sp_log @id_corrida, 'REPORTES OPERACION', 'OK', @n_dat, @msg;
END;
GO

/* Al terminar la asignación y la actualización (ops.sp_asignacion_486 / ops.sp_actualizacion_486): si falla no detiene la corrida */
CREATE OR ALTER PROCEDURE ops.sp_reportes_operacion_auto
    @id_corrida INT
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @msg NVARCHAR(2000), @json NVARCHAR(MAX);
    BEGIN TRY
        EXEC ops.sp_reportes_operacion @id_corrida;
    END TRY
    BEGIN CATCH
        SET @msg = CONCAT(ERROR_MESSAGE(), N' · Para repetirlo: EXEC ops.sp_reportes_operacion ', @id_corrida, N';');
        EXEC ops.sp_log @id_corrida, 'REPORTES OPERACION', 'ERROR', NULL, @msg;
        BEGIN TRY
            SET @json = (SELECT N'No salieron los reportes a Operación' AS TITULO, ERROR_MESSAGE() AS DETALLE,
                                CONCAT(N'Revisar el error y repetir: EXEC ops.sp_reportes_operacion ', @id_corrida, N';') AS ACCION
                         FOR JSON PATH, WITHOUT_ARRAY_WRAPPER);
            EXEC mail.sp_enviar @plantilla = 'HALLAZGO_486', @id_corrida = @id_corrida, @valores = @json;
        END TRY
        BEGIN CATCH
        END CATCH;
    END CATCH;
END;
GO
