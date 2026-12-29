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
        IF @cartera LIKE N'%[^A-Za-z0-9_ ]%' THROW 50569, 'REPORTE_CLAVE_CARTERA con caracteres inválidos.', 1;
        /* OPENQUERY: la consulta corre completa en el 50.53 (sin transacción distribuida) */
        DECLARE @rq NVARCHAR(1000) = N'SELECT COUNT(*) AS N, MAX(LTRIM(RTRIM(SUBSTRING(contra, 1, 8)))) AS C FROM '
                 + QUOTENAME(PARSENAME(@tabla, 3)) + N'.' + QUOTENAME(PARSENAME(@tabla, 2)) + N'.' + QUOTENAME(PARSENAME(@tabla, 1))
                 + N' WHERE cartera = ''' + @cartera + N'''';
        SET @sql = N'SELECT @n = N, @c = C FROM OPENQUERY(' + QUOTENAME(@srv) + N', ''' + REPLACE(@rq, N'''', N'''''') + N''');';
        BEGIN TRY
            EXEC sp_executesql @sql, N'@n INT OUTPUT, @c NVARCHAR(256) OUTPUT', @n = @n OUTPUT, @c = @clave OUTPUT;
        END TRY
        BEGIN CATCH
            SET @msg = CONCAT(N'Contraseña del ZIP (', @tabla, N' en ', @srv, N'): ', ERROR_MESSAGE());
            THROW 50570, @msg, 1;
        END CATCH;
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
            @q NVARCHAR(MAX), @sql NVARCHAR(MAX), @msg NVARCHAR(1000), @paso NVARCHAR(100) = N'';
    IF @tab_r LIKE N'%[^A-Za-z0-9_.]%' THROW 50563, 'CYBER_TABLA_ABANDONO con caracteres inválidos.', 1;
    IF @cliente LIKE '%[^0-9A-Za-z]%' THROW 50564, 'Cliente inválido.', 1;
    IF NOT EXISTS (SELECT 1 FROM sys.servers WHERE name = @srv)
    BEGIN
        SET @msg = CONCAT(N'No existe el servidor vinculado ', @srv, N'.');
        THROW 50565, @msg, 1;
    END;
    TRUNCATE TABLE stg.CYBER_RPT_DAT; TRUNCATE TABLE stg.CYBER_ACTFIL_REP; TRUNCATE TABLE stg.CYBER_PHONE_ALTA; TRUNCATE TABLE stg.CYBER_ESTATUS_REP;
    BEGIN TRY

    SET @q = N'select cast(to_char(CUENTA) as varchar2(400)) C01, cast(to_char(GRUPO) as varchar2(400)) C02, cast(to_char(ESTATUS) as varchar2(400)) C03, cast(to_char(FE_ULT_SR, ''MM/DD/YYYY'') as varchar2(400)) C04, '
           + N'cast(to_char(ULT_CA_SR) as varchar2(400)) C05, cast(to_char(ULT_CR_SR) as varchar2(400)) C06, cast(to_char(ABAN_SR) as varchar2(400)) C07, cast(to_char(FE_ULT_CR, ''MM/DD/YYYY'') as varchar2(400)) C08, '
           + N'cast(to_char(ABAN_CR) as varchar2(400)) C09, cast(to_char(tel1) as varchar2(400)) C10, cast(to_char(tel2) as varchar2(400)) C11, cast(to_char(tel3) as varchar2(400)) C12, '
           + N'cast(to_char(fe_pp) as varchar2(400)) C13, cast(to_char(ULT_VISITA) as varchar2(400)) C14, cast(to_char(ULT_CARTA) as varchar2(400)) C15, cast(to_char(ULT_SMS) as varchar2(400)) C16, '
           + N'cast(to_char(ULT_DISCA) as varchar2(400)) C17, cast(to_char(ULT_MAIL) as varchar2(400)) C18, cast(to_char(SEG_CICLO) as varchar2(400)) C19, cast(to_char(CLASIFICA) as varchar2(400)) C20, '
           + N'cast(to_char(sub_pro) as varchar2(400)) C21, cast(to_char(ult_herra) as varchar2(400)) C22, cast(to_char(CONT_VISITA) as varchar2(400)) C23, cast(to_char(CONT_CARTA) as varchar2(400)) C24, '
           + N'cast(to_char(CONT_SMS) as varchar2(400)) C25, cast(to_char(CONT_DIS) as varchar2(400)) C26, cast(to_char(CONT_MAIL) as varchar2(400)) C27, cast(to_char(ETIQUETA_5) as varchar2(400)) C28, '
           + N'cast(to_char(Ctn_Ls) as varchar2(400)) C29, cast(to_char(Ctn_Le) as varchar2(400)) C30, cast(to_char(etiqueta10) as varchar2(400)) C31 from ' + @tab_r;
    SET @paso = N'gestión de ' + @tab_r;
    SET @sql = N'INSERT INTO stg.CYBER_RPT_DAT SELECT LEFT(C01, 400), LEFT(C02, 400), LEFT(C03, 400), LEFT(C04, 400), LEFT(C05, 400), LEFT(C06, 400), LEFT(C07, 400), LEFT(C08, 400), LEFT(C09, 400), LEFT(C10, 400), LEFT(C11, 400), LEFT(C12, 400), LEFT(C13, 400), LEFT(C14, 400), LEFT(C15, 400), LEFT(C16, 400), LEFT(C17, 400), LEFT(C18, 400), LEFT(C19, 400), LEFT(C20, 400), LEFT(C21, 400), LEFT(C22, 400), LEFT(C23, 400), LEFT(C24, 400), LEFT(C25, 400), LEFT(C26, 400), LEFT(C27, 400), LEFT(C28, 400), LEFT(C29, 400), LEFT(C30, 400), LEFT(C31, 400) FROM OPENQUERY(' + QUOTENAME(@srv) + N', ''' + REPLACE(@q, N'''', N'''''') + N''');';
    EXEC (@sql);

    /* Cada columna va como cast(... as varchar2(400)): sin largo fijo, OraOLEDB reporta un tamaño al preparar y otro al ejecutar
       ("returned inconsistent metadata for a column ... C03") */
    /* Estatus de DELQMST (ahí se reflejan las actualizaciones; RPT_DAT_486_1 puede ir atrasada) */
    SET @q = N'select cast(to_char(DMACCT) as varchar2(400)) C01, cast(to_char(DMACRC2) as varchar2(400)) C02 from RCVRY.delqmst where DMACCTG = ''1'' and DMCOMPANY = ''' + @cliente + N''' and DMSTATUS is null';
    SET @paso = N'estatus de DELQMST';
    SET @sql = N'INSERT INTO stg.CYBER_ESTATUS_REP (CUENTA, ESTATUS) SELECT LEFT(C01, 400), LEFT(C02, 400) FROM OPENQUERY(' + QUOTENAME(@srv) + N', ''' + REPLACE(@q, N'''', N'''''') + N''');';
    EXEC (@sql);

    SET @q = N'select cast(to_char(ACACCT) as varchar2(400)) C01, cast(to_char(max(case when acrccode = ''SM'' then acactdte end), ''DD/MM/RR'') as varchar2(400)) C02, '
           + N'cast(to_char(max(case when acrccode = ''EM'' then acactdte end), ''DD/MM/RR'') as varchar2(400)) C03 '
           + N'from RCVRY.actfil where acacctg = ''1'' and ACACCODE = ''HR'' and acrccode in (''SM'', ''EM'') '
           + N'and ACACCT in (select DMACCT from RCVRY.DELQMST where DMACCTG = ''1'' and DMCOMPANY = ''' + @cliente + N''' and DMSTATUS is null) group by ACACCT';
    SET @paso = N'último SMS y correo de ACTFIL';
    SET @sql = N'INSERT INTO stg.CYBER_ACTFIL_REP (CUENTA, FE_SMS, FE_EMAIL) SELECT LEFT(C01, 400), LEFT(C02, 400), LEFT(C03, 400) FROM OPENQUERY(' + QUOTENAME(@srv) + N', ''' + REPLACE(@q, N'''', N'''''') + N''');';
    EXEC (@sql);

    SET @q = N'select cast(to_char(phacct) as varchar2(400)) C01, cast(to_char(phareacode) as varchar2(400)) C02, cast(to_char(phphone) as varchar2(400)) C03, '
           + N'cast(to_char(min(phdate), ''DD/MM/RR'') as varchar2(400)) C04 from RCVRY.PHONE '
           + N'where phacctg = ''1'' and phstatus = ''A'' and phacct like ''' + @cliente + N'-%'' group by phacct, phareacode, phphone';
    SET @paso = N'fecha de alta de PHONE';
    SET @sql = N'INSERT INTO stg.CYBER_PHONE_ALTA (CUENTA, AREA, TELEFONO, FE_ALTA) SELECT LEFT(C01, 400), LEFT(C02, 400), LEFT(C03, 400), LEFT(C04, 400) FROM OPENQUERY(' + QUOTENAME(@srv) + N', ''' + REPLACE(@q, N'''', N'''''') + N''');';
    EXEC (@sql);

    END TRY
    BEGIN CATCH
        SET @msg = CONCAT(N'CYBER (', @paso, N'): ', ERROR_MESSAGE());
        THROW 50568, @msg, 1;
    END CATCH;
    /* Una fila por cuenta (si RPT_DAT_486_1 trae repetidas, se queda una) */
    ;WITH x AS (SELECT ROW_NUMBER() OVER (PARTITION BY CUENTA ORDER BY (SELECT NULL)) AS RN FROM stg.CYBER_RPT_DAT) DELETE FROM x WHERE RN > 1;
    SET @msg = CONCAT(N'De CYBER: ', (SELECT COUNT(*) FROM stg.CYBER_RPT_DAT), N' cuentas de ', @tab_r,
                      N' (', (SELECT COUNT(*) FROM dat.DAT_486 d JOIN stg.CYBER_RPT_DAT r ON r.CUENTA = d.CUENTA2 WHERE d.CLIENTE = @cliente), N' cruzan con el DAT) · ',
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
    /* Sin lo de CYBER los reportes saldrían con teléfonos, estatus y fechas vacíos: no se generan ni se mandan (sale hallazgo).
       Con @sin_cyber = 1 (a mano) salen con lo que haya quedado de la última bajada. */
    IF @sin_cyber = 0
    BEGIN
        BEGIN TRY
            EXEC ops.sp_reporte_bajar_cyber @id_corrida;
        END TRY
        BEGIN CATCH
            SET @msg = CONCAT(N'No se mandaron los reportes a Operación: no se pudo bajar de CYBER (', ERROR_MESSAGE(), N'). ',
                              N'Sin eso saldrían sin teléfonos, estatus ni fechas. Corregir y repetir: EXEC ops.sp_reportes_operacion ', @id_corrida, N';');
            EXEC ops.sp_log @id_corrida, 'REPORTES CYBER', 'ERROR', NULL, @msg;
            THROW 50571, @msg, 1;
        END CATCH;
        DECLARE @n_cyber INT = (SELECT COUNT(*) FROM stg.CYBER_RPT_DAT),
                @n_cruce INT = (SELECT COUNT(*) FROM dat.DAT_486 d JOIN stg.CYBER_RPT_DAT r ON r.CUENTA = d.CUENTA2 WHERE d.CLIENTE = @cliente),
                @n_dat_c INT = (SELECT COUNT(*) FROM dat.DAT_486 WHERE CLIENTE = @cliente);
        IF @n_cyber = 0 OR (@n_dat_c > 0 AND @n_cruce = 0)
        BEGIN
            SET @msg = CONCAT(N'No se mandaron los reportes a Operación: ',
                              IIF(@n_cyber = 0, N'RPT_DAT_486_1 de CYBER vino vacía',
                                  CONCAT(N'ninguna de las ', @n_dat_c, N' cuentas del DAT cruza con las ', @n_cyber, N' de RPT_DAT_486_1 (CUENTA de CYBER contra CUENTA2)')),
                              N'. Revisar y repetir: EXEC ops.sp_reportes_operacion ', @id_corrida, N';');
            EXEC ops.sp_log @id_corrida, 'REPORTES CYBER', 'ERROR', NULL, @msg;
            THROW 50572, @msg, 1;
        END;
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
            DECLARE @det NVARCHAR(4000) = ERROR_MESSAGE(), @acc NVARCHAR(4000) = CONCAT(N'Revisar el error y repetir: EXEC ops.sp_reportes_operacion ', @id_corrida, N';');
            EXEC mail.sp_hallazgo @id_corrida, N'No salieron los reportes a Operación', @det, @acc;
        END TRY
        BEGIN CATCH
        END CATCH;
    END CATCH;
END;
GO
