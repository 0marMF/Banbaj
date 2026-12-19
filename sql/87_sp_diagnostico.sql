USE [BNABAJ_486];
GO
/* =====================================================================
   ops.sp_diagnostico: revisión del entorno para el equipo de asignaciones
   ---------------------------------------------------------------------
   Una tabla con lo que suele fallar sin avisar: servicios y opciones del
   servidor, conexiones (CYBER Oracle y SQL Server de CYBER), credenciales,
   carpetas de entrada y salida, escritura de archivos, ZIP con 7-Zip,
   Database Mail, jobs, corridas colgadas o con error, la primera asignación
   del mes de cada base maestra, y datos de
   configuración (plan de numeración, ladas, consecutivo, llave del DAT).
   Cada renglón: AREA, REVISION, RESULTADO (OK / AVISO / FALLA), VALOR y
   QUE_HACER. Nunca regresa datos de clientes.

     EXEC ops.sp_diagnostico;                  -- todo, con prueba real de escritura y ZIP
     EXEC ops.sp_diagnostico @escribir = 0;    -- sin escribir nada en disco
     EXEC ops.sp_diagnostico @cyber = 0;       -- sin consultar CYBER (si el servidor vinculado tarda)

   Con @escribir = 1 escribe _diagnostico_banbaj.txt en RUTA_SALIDA (ahí quedan todos
   los archivos y el ZIP de cada corrida), arma _diagnostico_banbaj.zip con 7-Zip y
   borra los dos al final.
   No toca el DAT, no escribe en CYBER y no manda correos.

   Errores completos: cada renglón que falla trae en ERROR_COMPLETO el error tal
   como lo dio SQL Server (Msg, nivel, estado, procedimiento, línea y texto
   completo) y lo que se estaba probando (consulta, ruta o comando). Al final sale
   el resultado PARA_COPIAR (y el mismo texto en la pestaña Mensajes): un solo
   texto con el servidor, la versión y todos los AVISO/FALLA con su error completo,
   listo para copiar y pegar a quien te ayude a corregirlo. Si el diagnóstico
   mismo truena a la mitad, lo que alcanzó a revisar sale igual, con un renglón
   FALLA que dice dónde se detuvo.
   ===================================================================== */
/* Traduce un mensaje de error común a qué hacer (lo usa ops.sp_diagnostico) */
CREATE OR ALTER FUNCTION ops.fn_diagnostico_ayuda (@e NVARCHAR(4000))
RETURNS NVARCHAR(1000)
AS
BEGIN
    RETURN CASE
        WHEN @e LIKE N'%ORA-12504%' OR @e LIKE N'%ORA-12514%' OR @e LIKE N'%ORA-12505%'
            THEN N'Oracle no reconoce el servicio: pon CYBER_ORACLE_ORIGEN como host:1521/SERVICIO (el servicio sale del tnsnames.ora o del DBA con lsnrctl status) y corre EXEC cfg.sp_cyber_conectar;'
        WHEN @e LIKE N'%ORA-12541%' OR @e LIKE N'%ORA-12170%' OR @e LIKE N'%ORA-12543%' OR @e LIKE N'%ORA-12545%'
            THEN N'No se llega a Oracle: revisa la IP y el puerto de CYBER_ORACLE_ORIGEN y que el firewall deje pasar al puerto 1521 desde este servidor.'
        WHEN @e LIKE N'%ORA-01017%'
            THEN N'Usuario o contraseña de Oracle incorrectos: vuelve a capturar CYBER_ORACLE (INSERT INTO cfg.CAPTURA_CREDENCIAL …) y corre EXEC cfg.sp_cyber_conectar;'
        WHEN @e LIKE N'%ORA-28000%' THEN N'La cuenta de Oracle está bloqueada: pide al DBA que la desbloquee.'
        WHEN @e LIKE N'%ORA-28001%' THEN N'La contraseña de Oracle expiró: cámbiala con el DBA, vuelve a capturar CYBER_ORACLE y corre EXEC cfg.sp_cyber_conectar;'
        WHEN @e LIKE N'%ORA-00904%'
            THEN N'Oracle no reconoce una columna (ORA-00904): la consulta o el script usa un campo que no existe en esa tabla de CYBER. Revisa el nombre de la columna en el mensaje con el DBA de CYBER.'
        WHEN @e LIKE N'%ORA-00054%' OR @e LIKE N'%ORA-00060%' OR @e LIKE N'%ORA-30006%'
            THEN N'Las cuentas estaban bloqueadas por otra sesión de CYBER (ORA-00054/00060): alguien o algún proceso las estaba modificando. Espera unos minutos y vuelve a correr el script a mano (EXEC ops.sp_cyber_ejecutar <corrida>, ''<SCRIPT>''; y después EXEC ops.sp_cyber_verificar <corrida>;).'
        WHEN @e LIKE N'%ORA-01722%' OR @e LIKE N'%ORA-01438%' OR @e LIKE N'%ORA-12899%' OR @e LIKE N'%ORA-01400%' OR @e LIKE N'%ORA-01841%' OR @e LIKE N'%ORA-01843%' OR @e LIKE N'%ORA-01858%'
            THEN N'Un valor no cabe o no tiene el formato de la columna de CYBER (número, largo, fecha o vacío): busca en ops.CYBER_SCRIPT de la corrida la sentencia con ese valor (el mensaje suele traer la columna) y corrige el dato o el formato en cfg.SALIDA.'
        WHEN @e LIKE N'%ORA-06550%' OR @e LIKE N'%PLS-%'
            THEN N'El bloque PL/SQL que se mandó a CYBER no compila (ORA-06550/PLS): el mensaje dice la línea; revisa esa sentencia en ops.CYBER_SCRIPT de la corrida.'
        WHEN @e LIKE N'%ORA-02049%' OR @e LIKE N'%ORA-01013%'
            THEN N'Se agotó el tiempo esperando en CYBER (ORA-02049/01013): había bloqueos o mucha carga. Vuelve a correr el script a mano más tarde.'
        WHEN @e LIKE N'%ORA-03113%' OR @e LIKE N'%ORA-03114%' OR @e LIKE N'%ORA-03135%' OR @e LIKE N'%ORA-12537%' OR @e LIKE N'%ORA-12560%'
            THEN N'Se cortó la conexión con CYBER a la mitad (ORA-03113/03114): revisa la red o si reiniciaron Oracle. Lo que alcanzó a correr ya quedó: corre EXEC ops.sp_cyber_verificar <corrida>; para ver qué falta y vuelve a correr solo eso.'
        WHEN @e LIKE N'%7399%' OR @e LIKE N'%7320%' OR @e LIKE N'%7303%' OR @e LIKE N'%7306%'
            THEN N'El proveedor de Oracle (servidor vinculado) devolvió un error: el detalle de Oracle viene en el mismo mensaje (busca ORA-). Si no trae ORA-, prueba el vínculo con SELECT * FROM OPENQUERY([CYBER], ''select 1 from dual''); y si falla, EXEC cfg.sp_cyber_conectar;'
        WHEN @e LIKE N'%ORA-00942%' OR @e LIKE N'%ORA-01031%' OR @e LIKE N'%ORA-04043%'
            THEN N'La tabla o el store no existe o el usuario de CYBER_ORACLE no tiene permiso: el DBA da el GRANT (lista en el manual, Permisos en CYBER para el arribo automático).'
        WHEN @e LIKE N'%OraOLEDB%' OR (@e LIKE N'%7302%' AND @e LIKE N'%Oracle%')
            THEN N'Proveedor de Oracle: instala el cliente de Oracle (OraOLEDB) en el servidor y en SSMS marca Permitir en proceso en Servidores vinculados > Proveedores > OraOLEDB.Oracle.'
        WHEN @e LIKE N'%MSOLEDBSQL%' OR @e LIKE N'%SQLNCLI%' OR @e LIKE N'%not registered%' OR @e LIKE N'%no está registrado%'
            THEN N'El proveedor del servidor vinculado no está instalado: pon UPDATE cfg.PARAMETRO SET VALOR = N''SQLNCLI11'' WHERE CLIENTE = ''486'' AND CLAVE = ''TELBAJ_PROVEEDOR''; (o instala MSOLEDBSQL) y corre EXEC cfg.sp_telbaj_conectar;'
        WHEN @e LIKE N'%Login failed%' OR @e LIKE N'%Error de inicio de sesión%' OR @e LIKE N'%inicio de sesión%'
            THEN N'El SQL Server rechazó el usuario: cada servidor tiene su credencial, CYBER_SQL para el 50.53 (SELECT en telbaj, telbaj1 y TENOVA1) y PNM_SQL para el 50.51 (SELECT en el plan de numeración). Captúrala con su usuario y contraseña y corre EXEC cfg.sp_telbaj_conectar;'
        WHEN @e LIKE N'%network-related%' OR @e LIKE N'%relacionado con la red%' OR @e LIKE N'%Named Pipes%' OR @e LIKE N'%TCP Provider%'
          OR @e LIKE N'%Proveedor TCP%' OR @e LIKE N'%timeout%' OR @e LIKE N'%tiempo de espera%'
            THEN N'No se llega al SQL Server de CYBER: revisa la dirección (TELBAJ_ORIGEN o el nombre del vínculo) y que el firewall deje pasar al puerto 1433.'
        WHEN @e LIKE N'%Invalid object name%' OR @e LIKE N'%nombre de objeto%'
            THEN N'La tabla no existe en el SQL Server de CYBER: revisa PNM_TABLA y TELBAJ_TABLAS (base.esquema.tabla).'
        WHEN @e LIKE N'%DATA ACCESS%' OR @e LIKE N'%acceso a datos%'
            THEN N'El servidor vinculado no tiene acceso a datos: vuelve a crearlo con EXEC cfg.sp_cyber_conectar; o EXEC cfg.sp_telbaj_conectar;'
        WHEN @e LIKE N'%RPC%' THEN N'El servidor vinculado no tiene rpc out: vuelve a crearlo con EXEC cfg.sp_cyber_conectar; o EXEC cfg.sp_telbaj_conectar;'
        WHEN @e LIKE N'%MSDTC%' OR @e LIKE N'%distributed transaction%' OR @e LIKE N'%transacción distribuida%'
            THEN N'Pidió transacción distribuida: vuelve a crear el vínculo (lo deja con remote proc transaction promotion = false).'
        WHEN @e LIKE N'%0x800A0046%' OR @e LIKE N'%Permission denied%' OR @e LIKE N'%Permiso denegado%' OR @e LIKE N'%Acceso denegado%' OR @e LIKE N'%Access is denied%'
            THEN N'Sin permiso de escritura: en la carpeta, Propiedades > Seguridad (y Compartir si es de red), da Modificar a la cuenta del servicio de SQL Server (renglón Cuenta del servicio).'
        WHEN @e LIKE N'%0x800A004C%' OR @e LIKE N'%Path not found%' OR @e LIKE N'%No se encontró la ruta%' OR @e LIKE N'%0x800A0044%'
            THEN N'La ruta no existe para la cuenta del servicio: si es de red usa la ruta completa (\\servidor\carpeta\…), no una unidad mapeada, y revisa que la carpeta exista.'
        WHEN @e LIKE N'%0x80042732%' THEN N'Versión vieja de la exportación: vuelve a correr sql/52_sp_exportar.sql.'
        WHEN @e LIKE N'%Ole Automation%' OR @e LIKE N'%sp_OACreate%'
            THEN N'Activa Ole Automation: EXEC sp_configure ''show advanced options'', 1; RECONFIGURE; EXEC sp_configure ''Ole Automation Procedures'', 1; RECONFIGURE;'
        WHEN @e LIKE N'%xp_cmdshell%'
            THEN N'Activa xp_cmdshell: EXEC sp_configure ''show advanced options'', 1; RECONFIGURE; EXEC sp_configure ''xp_cmdshell'', 1; RECONFIGURE;'
        ELSE N'' END;
END;
GO

CREATE OR ALTER PROCEDURE ops.sp_diagnostico
    @escribir BIT         = 1,
    @cyber    BIT         = 1,
    @cliente  VARCHAR(10) = '486'
AS
BEGIN
    SET NOCOUNT ON;
    CREATE TABLE #r (ORDEN INT IDENTITY(1,1), AREA NVARCHAR(40), REVISION NVARCHAR(200), RESULTADO VARCHAR(10),
                     VALOR NVARCHAR(400) NULL, QUE_HACER NVARCHAR(2000) NULL);
    CREATE TABLE #e (ORDEN INT NOT NULL, ERROR NVARCHAR(MAX) NOT NULL);   -- error completo de cada renglón que falló
    CREATE TABLE #n (N BIGINT NULL);
    CREATE TABLE #fe (EXISTE INT, ES_CARPETA INT, PADRE INT);
    DECLARE @v NVARCHAR(400), @n BIGINT, @sql NVARCHAR(MAX), @srv SYSNAME, @x INT, @ok BIT, @msg NVARCHAR(2000), @err NVARCHAR(MAX), @paso NVARCHAR(100) = N'inicio', @crlf NCHAR(2) = NCHAR(13) + NCHAR(10);

    BEGIN TRY

    /* ---------------- 1. Servidor ---------------- */
    SET @paso = N'1. Servidor';
    BEGIN TRY
        SELECT @v = MAX(CASE WHEN servicename LIKE N'SQL Server Agent%' THEN status_desc END) FROM sys.dm_server_services;
        INSERT INTO #r VALUES (N'Servidor', N'SQL Server Agent (corre el job)', IIF(@v = N'Running', 'OK', 'FALLA'), @v,
                               IIF(@v = N'Running', NULL, N'Sin él no corre el job. En el servidor: Administrador de configuración de SQL Server > Servicios de SQL Server > SQL Server Agent > Iniciar; en Propiedades > Servicio, Modo de inicio = Automático (o en services.msc).'));
        SELECT @v = MAX(CASE WHEN servicename LIKE N'SQL Server (%' THEN service_account END) FROM sys.dm_server_services;
        INSERT INTO #r VALUES (N'Servidor', N'Cuenta del servicio de SQL Server (la que escribe archivos y entra a Q:)', 'OK', @v,
                               N'Esa cuenta necesita Modificar en RUTA_SALIDA (archivos, scripts y ZIP de cada corrida) y Lectura en la carpeta de entrada de Q: (Propiedades > Seguridad y Compartir de cada carpeta). Si es una cuenta virtual (NT Service\…), en red se ve como la cuenta de equipo DOMINIO\SERVIDOR$.');
    END TRY
    BEGIN CATCH
        SET @err = CONCAT(N'Msg ', ERROR_NUMBER(), N', Nivel ', ERROR_SEVERITY(), N', Estado ', ERROR_STATE(), N', Procedimiento ', ISNULL(ERROR_PROCEDURE(), N'-'), N', Línea ', ERROR_LINE(), N': ', ERROR_MESSAGE());
        INSERT INTO #r VALUES (N'Servidor', N'Servicios de SQL Server', 'AVISO', NULL, N'Sin permiso VIEW SERVER STATE para revisarlos; córrelo con un usuario administrador.');
        INSERT INTO #e VALUES (SCOPE_IDENTITY(), CONCAT(@err, N' · Contexto: SELECT … FROM sys.dm_server_services'));
    END CATCH;
    INSERT INTO #r
    SELECT N'Servidor', CONCAT(N'Opción ', name), IIF(CAST(value_in_use AS INT) = 1, 'OK', 'FALLA'), CAST(value_in_use AS NVARCHAR(10)),
           IIF(CAST(value_in_use AS INT) = 1, NULL, CONCAT(N'EXEC sp_configure ''show advanced options'', 1; RECONFIGURE; EXEC sp_configure ''', name, N''', 1; RECONFIGURE; (',
               CASE name WHEN N'Ole Automation Procedures' THEN N'escribir archivos)' WHEN N'xp_cmdshell' THEN N'ZIP de retiros con 7-Zip)' ELSE N'correos)' END))
    FROM sys.configurations WHERE name IN (N'Ole Automation Procedures', N'xp_cmdshell', N'Database Mail XPs');

    /* ---------------- 2. Credenciales ---------------- */
    SET @paso = N'2. Credenciales';
    INSERT INTO #r
    SELECT N'Credenciales', CONCAT(N'Credencial ', s.SISTEMA, s.NOTA),
           CASE WHEN c.SISTEMA IS NOT NULL THEN 'OK' WHEN s.OBLIGATORIA = 1 THEN 'FALLA' ELSE 'AVISO' END,
           IIF(c.SISTEMA IS NULL, N'no capturada', N'capturada'),
           IIF(c.SISTEMA IS NULL, CONCAT(N'INSERT INTO cfg.CAPTURA_CREDENCIAL (SISTEMA, USUARIO, CLAVE) VALUES (''', s.SISTEMA, N''', N''usuario'', N''contraseña'');', s.SIN), NULL)
    FROM (VALUES ('CYBER_ORACLE', N' (Oracle de CYBER)', 1, N' Después: EXEC cfg.sp_cyber_conectar;'),
                 ('ZIP_RETIROS', N' (contraseña del ZIP de retiros)', 1, N' El usuario puede ser zip; la contraseña acepta {MM} y {AAAA} (ej. *Bajio{MM}{AAAA}).'),
                 ('CYBER_SQL', N' (SQL Server 192.168.50.53, quejas; opcional)', 0, N' Sin ella el vínculo entra con la cuenta de Windows del servicio. Después: EXEC cfg.sp_telbaj_conectar;'),
                 ('PNM_SQL', N' (SQL Server 192.168.50.51, plan de numeración; opcional)', 0, N' Usuario y contraseña del 50.51 (son distintos a los del 50.53). Sin ella el vínculo del plan usa CYBER_SQL. Después: EXEC cfg.sp_telbaj_conectar;')) s(SISTEMA, NOTA, OBLIGATORIA, SIN)
    LEFT JOIN cfg.CREDENCIAL c ON c.SISTEMA = s.SISTEMA;
    DECLARE @u NVARCHAR(128), @k NVARCHAR(256);
    BEGIN TRY
        IF EXISTS (SELECT 1 FROM cfg.CREDENCIAL WHERE SISTEMA = 'CYBER_ORACLE')
        BEGIN
            EXEC cfg.sp_credencial_leer 'CYBER_ORACLE', @u OUTPUT, @k OUTPUT;
            INSERT INTO #r VALUES (N'Credenciales', N'Las contraseñas se pueden descifrar en este servidor', 'OK', NULL, NULL);
        END;
    END TRY
    BEGIN CATCH
        SET @err = CONCAT(N'Msg ', ERROR_NUMBER(), N', Nivel ', ERROR_SEVERITY(), N', Estado ', ERROR_STATE(), N', Procedimiento ', ISNULL(ERROR_PROCEDURE(), N'-'), N', Línea ', ERROR_LINE(), N': ', ERROR_MESSAGE());
        INSERT INTO #r VALUES (N'Credenciales', N'Las contraseñas se pueden descifrar en este servidor', 'FALLA', NULL,
                               N'Pasa si la base se restauró en otro servidor. Vuelve a capturar cada credencial con INSERT INTO cfg.CAPTURA_CREDENCIAL (SISTEMA, USUARIO, CLAVE) VALUES (…); (reemplaza la anterior) y corre EXEC cfg.sp_cyber_conectar; y EXEC cfg.sp_telbaj_conectar;');
        INSERT INTO #e VALUES (SCOPE_IDENTITY(), @err);
    END CATCH;
    SET @v = cfg.fn_param(@cliente, 'CYBER_ORACLE_ORIGEN');
    INSERT INTO #r VALUES (N'Credenciales', N'CYBER_ORACLE_ORIGEN con puerto y servicio', IIF(@v LIKE N'%:%/%' OR (@v NOT LIKE N'%[0-9].[0-9]%' AND NULLIF(@v, N'') IS NOT NULL), 'OK', 'FALLA'),
                           NULLIF(@v, N''), IIF(@v LIKE N'%:%/%', NULL, N'UPDATE cfg.PARAMETRO SET VALOR = N''192.168.90.10:1521/NOMBRE_SERVICIO'' WHERE CLIENTE = ''486'' AND CLAVE = ''CYBER_ORACLE_ORIGEN''; y EXEC cfg.sp_cyber_conectar; (el servicio sale del tnsnames.ora o del DBA). Se borra al volver a correr la semilla.'));

    /* ---------------- 3. Conexiones ---------------- */
    SET @paso = N'3. Conexiones';
    SET @srv = ISNULL(NULLIF(cfg.fn_param(@cliente, 'CYBER_LINKED_SERVER'), N''), N'CYBER');
    IF NOT EXISTS (SELECT 1 FROM sys.servers WHERE name = @srv)
        INSERT INTO #r VALUES (N'Conexiones', CONCAT(N'Servidor vinculado ', @srv, N' (Oracle de CYBER)'), 'FALLA', N'no existe', N'Primero captura CYBER_ORACLE y pon CYBER_ORACLE_ORIGEN (renglones de arriba); luego EXEC cfg.sp_cyber_conectar;');
    ELSE IF @cyber = 1
    BEGIN
        DECLARE @c TABLE (ORDEN INT IDENTITY(1,1), REVISION NVARCHAR(200), Q NVARCHAR(2000), MINIMO BIGINT, QUE NVARCHAR(400));
        INSERT INTO @c (REVISION, Q, MINIMO, QUE) VALUES
            (CONCAT(N'Conexión a ', @srv, N' (Oracle)'), N'select 1 from dual', 1, N'Revisar origen, credencial y que el servidor llegue al puerto de Oracle.'),
            (N'Cuentas activas del 486 en DELQMST', CONCAT(N'select count(*) from RCVRY.delqmst where dmacctg = ''1'' and dmcompany = ''', @cliente, N''' and dmstatus is null'), 1, N'Sin cuentas activas: revisar permisos SELECT en DELQMST.'),
            (N'Ladas válidas en PHNVAL', CONCAT(N'select count(*) from ', ISNULL(NULLIF(cfg.fn_param(@cliente, 'CYBER_TABLA_LADAS'), N''), N'RCVRY.PHNVAL')), 1, N'Revisar CYBER_TABLA_LADAS y el permiso SELECT.');
        DECLARE @rev NVARCHAR(200), @q NVARCHAR(2000), @min BIGINT, @que NVARCHAR(400);
        DECLARE cc CURSOR LOCAL FAST_FORWARD FOR SELECT REVISION, Q, MINIMO, QUE FROM @c ORDER BY ORDEN;
        OPEN cc; FETCH NEXT FROM cc INTO @rev, @q, @min, @que;
        WHILE @@FETCH_STATUS = 0
        BEGIN
            BEGIN TRY
                DELETE FROM #n;
                SET @sql = N'INSERT INTO #n (N) EXEC (N''' + REPLACE(@q, N'''', N'''''') + N''') AT ' + QUOTENAME(@srv) + N';';
                EXEC (@sql);
                SET @n = (SELECT TOP (1) N FROM #n);
                INSERT INTO #r VALUES (N'Conexiones', @rev, IIF(@n >= @min, 'OK', 'FALLA'), CAST(@n AS NVARCHAR(30)), IIF(@n >= @min, NULL, @que));
            END TRY
            BEGIN CATCH
                SET @err = CONCAT(N'Msg ', ERROR_NUMBER(), N', Nivel ', ERROR_SEVERITY(), N', Estado ', ERROR_STATE(), N', Procedimiento ', ISNULL(ERROR_PROCEDURE(), N'-'), N', Línea ', ERROR_LINE(), N': ', ERROR_MESSAGE());
                INSERT INTO #r VALUES (N'Conexiones', @rev, 'FALLA', NULL, LEFT(CONCAT(ops.fn_diagnostico_ayuda(ERROR_MESSAGE()), N' · ', @que, N' · Error: ', ERROR_MESSAGE()), 2000));
                INSERT INTO #e VALUES (SCOPE_IDENTITY(), CONCAT(@err, N' · Contexto: servidor vinculado ', QUOTENAME(@srv), N', consulta: ', @q,
                                                        N' · Si es error del servidor vinculado, la pestaña Mensajes de SSMS trae también el mensaje del proveedor (ORA-…): cópialo junto con esto.'));
            END CATCH;
            FETCH NEXT FROM cc INTO @rev, @q, @min, @que;
        END;
        CLOSE cc; DEALLOCATE cc;
        /* Stores de Banbaj en CYBER, uno por uno (los de CYBER_PROC_*) */
        BEGIN TRY
            DECLARE @st_faltan NVARCHAR(2000), @st_det NVARCHAR(2000), @st_err NVARCHAR(MAX);
            EXEC ops.sp_cyber_stores_estado @cliente, NULL, @st_faltan OUTPUT, @st_det OUTPUT, @st_err OUTPUT;
            INSERT INTO #r VALUES (N'Conexiones', N'Stores de Banbaj en CYBER (existe, VALID y con EXECUTE)', IIF(@st_faltan IS NULL, 'OK', 'FALLA'), LEFT(@st_det, 400),
                                   IIF(@st_faltan IS NULL, NULL, CONCAT(N'Faltan o no sirven: ', @st_faltan, N'. El DBA los instala desde cyber/486/oracle/ (stores nuevos; los de producción no se tocan) ',
                                                                        N'y da EXECUTE al usuario del servidor vinculado. ',
                                                                        IIF(@st_err IS NULL, N'', N'INVALID = existe pero no compila (le falta una tabla, una columna o un permiso): los errores de Oracle van en "Error completo". '),
                                                                        N'Sin el de teléfonos, el arribo de teléfonos se detiene antes de tocar CYBER.')));
            IF @st_err IS NOT NULL
                INSERT INTO #e VALUES (SCOPE_IDENTITY(), CONCAT(N'Errores de compilación en CYBER (all_errors): ', @st_err));
        END TRY
        BEGIN CATCH
            INSERT INTO #r VALUES (N'Conexiones', N'Stores de Banbaj en CYBER (existe, VALID y con EXECUTE)', 'FALLA', NULL,
                                   LEFT(CONCAT(ops.fn_diagnostico_ayuda(ERROR_MESSAGE()), N' · Error: ', ERROR_MESSAGE()), 2000));
        END CATCH;
    END;
    /* SQL Server de CYBER: quejas (TELBAJ_LINKED_SERVER) y plan de numeración (PNM_LINKED_SERVER) */
    DECLARE @tsrv SYSNAME = NULLIF(LTRIM(RTRIM(cfg.fn_param(@cliente, 'TELBAJ_LINKED_SERVER'))), N''),
            @pnm NVARCHAR(300) = NULLIF(LTRIM(RTRIM(cfg.fn_param(@cliente, 'PNM_TABLA'))), N''),
            @tq NVARCHAR(MAX) = ops.fn_telbaj_consulta(ISNULL(cfg.fn_param(@cliente, 'TELBAJ_TABLAS'), N'cyber.dbo.telbaj,cyber.dbo.telbaj1,tenova.dbo.TENOVA1'),
                                                       ISNULL(cfg.fn_param(@cliente, 'TELBAJ_GRUPO'), N'1'));
    DECLARE @psrv SYSNAME = ISNULL(NULLIF(LTRIM(RTRIM(cfg.fn_param(@cliente, 'PNM_LINKED_SERVER'))), N''), @tsrv);
    DECLARE @s TABLE (ORDEN INT IDENTITY(1,1), SRV SYSNAME NULL, PARAMETRO NVARCHAR(40), REVISION NVARCHAR(200), Q NVARCHAR(MAX) NULL, MINIMO BIGINT, QUE NVARCHAR(600));
    INSERT INTO @s (SRV, PARAMETRO, REVISION, Q, MINIMO, QUE) VALUES
        (@tsrv, N'TELBAJ_LINKED_SERVER', CONCAT(N'Conexión a ', @tsrv, N' (quejas de teléfonos)'), N'select 1 as n', 1, N''),
        (@tsrv, N'TELBAJ_LINKED_SERVER', N'Quejas (telbaj, telbaj1, TENOVA1) se leen juntas', N'select count(*) as n from (' + @tq + N') x', 0,
         N'Revisa TELBAJ_TABLAS (base.esquema.tabla) y el permiso SELECT en cada tabla.');
    IF @pnm IS NOT NULL AND OBJECT_ID(@pnm) IS NULL AND @pnm NOT LIKE N'%[^A-Za-z0-9_.]%'
    BEGIN
        IF ISNULL(@psrv, N'') <> ISNULL(@tsrv, N'')
            INSERT INTO @s (SRV, PARAMETRO, REVISION, Q, MINIMO, QUE) VALUES (@psrv, N'PNM_LINKED_SERVER', CONCAT(N'Conexión a ', @psrv, N' (plan de numeración)'), N'select 1 as n', 1, N'');
        INSERT INTO @s (SRV, PARAMETRO, REVISION, Q, MINIMO, QUE) VALUES
            (@psrv, N'PNM_LINKED_SERVER', CONCAT(N'Plan de numeración en ', @pnm, N' (', @psrv, N')'), CONCAT(N'select count(*) as n from ', @pnm), 1,
             N'Revisa PNM_TABLA (base.esquema.tabla) y que tenga las columnas LADA, SERIE, NUMINI, NUMFIN y TIPORED.');
    END;
    DECLARE @ss SYSNAME, @sp NVARCHAR(40), @sr NVARCHAR(200), @sq NVARCHAR(MAX), @smin BIGINT, @sque NVARCHAR(600);
    DECLARE cs CURSOR LOCAL FAST_FORWARD FOR SELECT SRV, PARAMETRO, REVISION, Q, MINIMO, QUE FROM @s ORDER BY ORDEN;
    OPEN cs; FETCH NEXT FROM cs INTO @ss, @sp, @sr, @sq, @smin, @sque;
    WHILE @@FETCH_STATUS = 0
    BEGIN
        IF @ss IS NULL OR NOT EXISTS (SELECT 1 FROM sys.servers WHERE name = @ss)
        BEGIN
            IF @sq = N'select 1 as n'
                INSERT INTO #r VALUES (N'Conexiones', CONCAT(N'Servidor vinculado ', ISNULL(@ss, CONCAT(N'(', @sp, N' vacío)'))), 'FALLA', N'no existe',
                                       N'EXEC cfg.sp_telbaj_conectar; (crea los vínculos a 192.168.50.53 y 192.168.50.51) y después EXEC ops.sp_telefonos_refrescar_cyber;');
        END
        ELSE IF @cyber = 1
        BEGIN
            BEGIN TRY
                IF @sq IS NULL THROW 50461, 'TELBAJ_TABLAS no tiene tablas válidas (base.esquema.tabla).', 1;
                DELETE FROM #n;
                SET @sql = N'INSERT INTO #n (N) SELECT n FROM OPENQUERY(' + QUOTENAME(@ss) + N', ''' + REPLACE(@sq, N'''', N'''''') + N''');';
                EXEC (@sql);
                SET @n = (SELECT TOP (1) N FROM #n);
                INSERT INTO #r VALUES (N'Conexiones', @sr, IIF(@n >= @smin, 'OK', 'FALLA'), IIF(@sq = N'select 1 as n', NULL, CAST(@n AS NVARCHAR(30))),
                                       IIF(@n >= @smin, NULL, N'La tabla está vacía.'));
            END TRY
            BEGIN CATCH
                SET @err = CONCAT(N'Msg ', ERROR_NUMBER(), N', Nivel ', ERROR_SEVERITY(), N', Estado ', ERROR_STATE(), N', Procedimiento ', ISNULL(ERROR_PROCEDURE(), N'-'), N', Línea ', ERROR_LINE(), N': ', ERROR_MESSAGE());
                INSERT INTO #r VALUES (N'Conexiones', @sr, 'FALLA', NULL,
                                       LEFT(CONCAT(NULLIF(ops.fn_diagnostico_ayuda(ERROR_MESSAGE()), N'') + N' · ', NULLIF(@sque, N'') + N' · ',
                                                   N'Revisa TELBAJ_PROVEEDOR, el origen y la credencial (CYBER_SQL para el 50.53, PNM_SQL para el 50.51); luego EXEC cfg.sp_telbaj_conectar; · Error: ', ERROR_MESSAGE()), 2000));
                INSERT INTO #e VALUES (SCOPE_IDENTITY(), CONCAT(@err, N' · Contexto: servidor vinculado ', QUOTENAME(@ss), N' (', @sp, N'), consulta: ', ISNULL(@sq, N'(sin consulta)'),
                                                        N' · La pestaña Mensajes de SSMS puede traer también el mensaje del proveedor: cópialo junto con esto.'));
            END CATCH;
        END;
        FETCH NEXT FROM cs INTO @ss, @sp, @sr, @sq, @smin, @sque;
    END;
    CLOSE cs; DEALLOCATE cs;

    /* ---------------- 4. Carpetas ---------------- */
    SET @paso = N'4. Carpetas';
    DECLARE @carpetas TABLE (ORDEN INT IDENTITY(1,1), REVISION NVARCHAR(200), RUTA NVARCHAR(400), ESCRIBIR BIT);
    INSERT INTO @carpetas (REVISION, RUTA, ESCRIBIR)
    SELECT CONCAT(N'Carpeta de salida (', CLAVE, N')'), VALOR, 1 FROM cfg.PARAMETRO
    WHERE CLIENTE = @cliente AND CLAVE = 'RUTA_SALIDA' AND NULLIF(VALOR, N'') IS NOT NULL;
    INSERT INTO @carpetas (REVISION, RUTA, ESCRIBIR)
    SELECT CONCAT(N'Carpeta de entrada de hoy (', STRING_AGG(CAST(CODIGO AS NVARCHAR(MAX)), N', '), N')'), R, 0
    FROM (SELECT DISTINCT CODIGO, cfg.fn_ruta(RUTA, CAST(GETDATE() AS DATE)) AS R FROM cfg.ARCHIVO WHERE CLIENTE = @cliente AND ACTIVO = 1) a
    GROUP BY R;
    DECLARE @ruta NVARCHAR(400), @esc BIT, @archivo NVARCHAR(400), @fso INT, @hr INT;
    DECLARE ck CURSOR LOCAL FAST_FORWARD FOR SELECT REVISION, RUTA, ESCRIBIR FROM @carpetas ORDER BY ORDEN;
    OPEN ck; FETCH NEXT FROM ck INTO @rev, @ruta, @esc;
    WHILE @@FETCH_STATUS = 0
    BEGIN
        IF RIGHT(@ruta, 1) <> N'\' SET @ruta += N'\';
        DELETE FROM #fe;
        BEGIN TRY
            INSERT INTO #fe EXEC master.dbo.xp_fileexist @ruta;
        END TRY
        BEGIN CATCH
        END CATCH;
        SET @x = (SELECT TOP (1) ES_CARPETA FROM #fe);
        IF @esc = 0
            INSERT INTO #r VALUES (N'Carpetas', @rev, IIF(@x = 1, 'OK', 'AVISO'), @ruta,
                                   IIF(@x = 1, NULL, N'Normal si hoy no ha llegado nada. Si ya llegaron archivos: la cuenta del servicio necesita Lectura en esa carpeta de red, o la ruta de cfg.ARCHIVO está mal (UPDATE cfg.ARCHIVO SET RUTA = N''…'' WHERE CLIENTE = ''486'' AND CODIGO = ''…'';).'));
        ELSE IF @escribir = 0
            INSERT INTO #r VALUES (N'Carpetas', @rev, IIF(@x = 1, 'OK', 'AVISO'), @ruta, IIF(@x = 1, NULL, N'No existe todavía (se crea al exportar) o la cuenta del servicio no la ve.'));
        ELSE
        BEGIN
            /* Prueba real: crear la carpeta, escribir un archivo, comprobarlo y borrarlo */
            SET @archivo = @ruta + N'_diagnostico_banbaj.txt';
            BEGIN TRY
                EXEC ops.sp_crear_carpeta @ruta;
                IF OBJECT_ID('tempdb..#archivo_lineas') IS NOT NULL DROP TABLE #archivo_lineas;
                CREATE TABLE #archivo_lineas (NUM INT NOT NULL, LINEA NVARCHAR(4000) NOT NULL);
                INSERT INTO #archivo_lineas VALUES (1, CONCAT(N'Banbaj diagnóstico ', CONVERT(CHAR(19), SYSDATETIME(), 120), N' · se borra solo'));
                EXEC ops.sp_escribir_archivo @archivo;
                DELETE FROM #fe;
                INSERT INTO #fe EXEC master.dbo.xp_fileexist @archivo;
                IF (SELECT TOP (1) EXISTE FROM #fe) = 1
                    INSERT INTO #r VALUES (N'Carpetas', CONCAT(@rev, N': crear carpeta y escribir'), 'OK', @ruta, NULL);
                ELSE
                    INSERT INTO #r VALUES (N'Carpetas', CONCAT(@rev, N': crear carpeta y escribir'), 'FALLA', @ruta, N'El archivo no quedó escrito: en la carpeta, Propiedades > Seguridad (y Compartir si es de red), da Modificar a la cuenta del servicio de SQL Server.');
                IF @rev NOT LIKE N'%RUTA_SALIDA%'          -- el de RUTA_SALIDA se usa abajo para el ZIP y se borra después
                BEGIN
                    EXEC @hr = sp_OACreate 'Scripting.FileSystemObject', @fso OUT;
                    IF @hr = 0 EXEC sp_OAMethod @fso, 'DeleteFile', NULL, @archivo;
                    IF @fso IS NOT NULL EXEC sp_OADestroy @fso;
                    SET @fso = NULL;
                END;
            END TRY
            BEGIN CATCH
                SET @err = CONCAT(N'Msg ', ERROR_NUMBER(), N', Nivel ', ERROR_SEVERITY(), N', Estado ', ERROR_STATE(), N', Procedimiento ', ISNULL(ERROR_PROCEDURE(), N'-'), N', Línea ', ERROR_LINE(), N': ', ERROR_MESSAGE());
                INSERT INTO #r VALUES (N'Carpetas', CONCAT(@rev, N': crear carpeta y escribir'), 'FALLA', @ruta, LEFT(CONCAT(NULLIF(ops.fn_diagnostico_ayuda(ERROR_MESSAGE()), N''), N' · Error: ', ERROR_MESSAGE()), 2000));
                INSERT INTO #e VALUES (SCOPE_IDENTITY(), CONCAT(@err, N' · Contexto: archivo ', @archivo));
            END CATCH;
        END;
        FETCH NEXT FROM ck INTO @rev, @ruta, @esc;
    END;
    CLOSE ck; DEALLOCATE ck;

    /* ---------------- 5. ZIP con 7-Zip ---------------- */
    SET @paso = N'5. ZIP con 7-Zip';
    DECLARE @siete NVARCHAR(400) = ISNULL(NULLIF(cfg.fn_param(@cliente, 'RUTA_7ZIP'), N''), N'C:\Program Files\7-Zip\7z.exe'),
            @cz NVARCHAR(400) = NULLIF(cfg.fn_param(@cliente, 'RUTA_SALIDA'), N''), @zip NVARCHAR(400), @cmd NVARCHAR(4000);
    DELETE FROM #fe;
    BEGIN TRY INSERT INTO #fe EXEC master.dbo.xp_fileexist @siete; END TRY BEGIN CATCH END CATCH;
    SET @x = (SELECT TOP (1) EXISTE FROM #fe);
    INSERT INTO #r VALUES (N'ZIP', N'7-Zip instalado (RUTA_7ZIP)', IIF(@x = 1, 'OK', 'FALLA'), @siete, IIF(@x = 1, NULL, N'Instala 7-Zip (64 bits, 7-zip.org) en el servidor de SQL Server, o pon su ruta: UPDATE cfg.PARAMETRO SET VALOR = N''C:\Program Files\7-Zip\7z.exe'' WHERE CLIENTE = ''486'' AND CLAVE = ''RUTA_7ZIP'';'));
    IF @escribir = 1 AND @x = 1 AND @cz IS NOT NULL
       AND (SELECT CAST(value_in_use AS INT) FROM sys.configurations WHERE name = N'xp_cmdshell') = 1
    BEGIN
        IF RIGHT(@cz, 1) <> N'\' SET @cz += N'\';
        SELECT @archivo = @cz + N'_diagnostico_banbaj.txt', @zip = @cz + N'_diagnostico_banbaj.zip';
        SET @cmd = N'""' + @siete + N'" a -tzip -mem=ZipCrypto -pdiagnostico -y "' + @zip + N'" "' + @archivo + N'""';
        DECLARE @salida TABLE (LINEA NVARCHAR(4000) NULL);
        BEGIN TRY
            INSERT INTO @salida EXEC master.dbo.xp_cmdshell @cmd;
            DELETE FROM #fe;
            INSERT INTO #fe EXEC master.dbo.xp_fileexist @zip;
            SET @ok = IIF((SELECT TOP (1) EXISTE FROM #fe) = 1 AND EXISTS (SELECT 1 FROM @salida WHERE LINEA LIKE N'%Everything is Ok%'), 1, 0);
            SET @msg = (SELECT STRING_AGG(CAST(LINEA AS NVARCHAR(MAX)), N' ') FROM @salida WHERE LINEA LIKE N'%ERROR%' OR LINEA LIKE N'%denied%' OR LINEA LIKE N'%no se reconoce%' OR LINEA LIKE N'%not recognized%');
            INSERT INTO #r VALUES (N'ZIP', N'Armar un ZIP con contraseña en RUTA_SALIDA (como el de retiros)', IIF(@ok = 1, 'OK', 'FALLA'), @zip,
                                   IIF(@ok = 1, NULL, LEFT(CONCAT(N'7-Zip no terminó bien. ', NULLIF(ops.fn_diagnostico_ayuda(@msg), N''), N' Revisa que la cuenta del servicio tenga Modificar en RUTA_SALIDA. Salida: ', @msg), 2000)));
            IF @ok = 0
                INSERT INTO #e SELECT SCOPE_IDENTITY(), CONCAT(N'Salida completa de 7-Zip: ', STRING_AGG(CAST(ISNULL(LINEA, N'') AS NVARCHAR(MAX)), @crlf),
                                                         N' · Comando: ', REPLACE(@cmd, N'-pdiagnostico', N'-p****')) FROM @salida;
        END TRY
        BEGIN CATCH
            SET @err = CONCAT(N'Msg ', ERROR_NUMBER(), N', Nivel ', ERROR_SEVERITY(), N', Estado ', ERROR_STATE(), N', Procedimiento ', ISNULL(ERROR_PROCEDURE(), N'-'), N', Línea ', ERROR_LINE(), N': ', ERROR_MESSAGE());
            INSERT INTO #r VALUES (N'ZIP', N'Armar un ZIP con contraseña en RUTA_SALIDA (como el de retiros)', 'FALLA', @zip, LEFT(CONCAT(NULLIF(ops.fn_diagnostico_ayuda(ERROR_MESSAGE()), N''), N' · Error: ', ERROR_MESSAGE()), 2000));
            INSERT INTO #e VALUES (SCOPE_IDENTITY(), CONCAT(@err, N' · Contexto: comando ', REPLACE(@cmd, N'-pdiagnostico', N'-p****')));
        END CATCH;
        BEGIN TRY
            EXEC @hr = sp_OACreate 'Scripting.FileSystemObject', @fso OUT;
            IF @hr = 0
            BEGIN
                EXEC sp_OAMethod @fso, 'FileExists', @x OUT, @zip;      IF @x = 1 EXEC sp_OAMethod @fso, 'DeleteFile', NULL, @zip;
                EXEC sp_OAMethod @fso, 'FileExists', @x OUT, @archivo;  IF @x = 1 EXEC sp_OAMethod @fso, 'DeleteFile', NULL, @archivo;
                EXEC sp_OADestroy @fso;
            END;
        END TRY
        BEGIN CATCH
        END CATCH;
    END
    ELSE IF @escribir = 1
    BEGIN
        INSERT INTO #r VALUES (N'ZIP', N'Armar un ZIP con contraseña en RUTA_SALIDA', 'AVISO', NULL, N'No se probó: falta 7-Zip, RUTA_SALIDA o xp_cmdshell (ver arriba).');
        IF @cz IS NOT NULL
        BEGIN TRY
            IF RIGHT(@cz, 1) <> N'\' SET @cz += N'\';
            SET @archivo = @cz + N'_diagnostico_banbaj.txt';
            EXEC @hr = sp_OACreate 'Scripting.FileSystemObject', @fso OUT;
            IF @hr = 0
            BEGIN
                EXEC sp_OAMethod @fso, 'FileExists', @x OUT, @archivo;  IF @x = 1 EXEC sp_OAMethod @fso, 'DeleteFile', NULL, @archivo;
                EXEC sp_OADestroy @fso;
            END;
        END TRY
        BEGIN CATCH
        END CATCH;
    END;

    /* ---------------- 6. Correo ---------------- */
    SET @paso = N'6. Correo';
    INSERT INTO #r
    SELECT N'Correo', CONCAT(N'Perfil de Database Mail ', p.PERFIL), IIF(sp.name IS NOT NULL, 'OK', 'FALLA'), IIF(sp.name IS NOT NULL, N'existe', N'no existe'),
           IIF(sp.name IS NOT NULL, NULL, N'Corre sql/instalacion/01_configurar_servidor.sql (crea la cuenta SMTP 192.168.50.7 y el perfil asig.486.cdmx y manda un correo de prueba), o si el perfil tiene otro nombre: UPDATE mail.PLANTILLA SET PERFIL_DBMAIL = N''<perfil>'';')
    FROM (SELECT DISTINCT PERFIL_DBMAIL AS PERFIL FROM mail.PLANTILLA) p
    LEFT JOIN msdb.dbo.sysmail_profile sp ON sp.name = p.PERFIL;
    SET @n = (SELECT COUNT(*) FROM msdb.dbo.sysmail_faileditems WHERE send_request_date >= DATEADD(DAY, -7, GETDATE()));
    INSERT INTO #r VALUES (N'Correo', N'Correos fallidos en Database Mail (7 días)', IIF(@n = 0, 'OK', 'FALLA'), CAST(@n AS NVARCHAR(30)),
                           IIF(@n = 0, NULL, N'Detalle: SELECT TOP 20 log_date, description FROM msdb.dbo.sysmail_event_log ORDER BY log_date DESC;. Lo común: servidor SMTP o puerto mal (cuenta en sql/instalacion/01_configurar_servidor.sql), el SMTP no acepta a este servidor (pedir relay a sistemas) o un destinatario inválido.'));
    SET @n = (SELECT COUNT(*) FROM msdb.dbo.sysmail_unsentitems WHERE send_request_date < DATEADD(MINUTE, -30, GETDATE()));
    INSERT INTO #r VALUES (N'Correo', N'Correos atorados sin enviar (más de 30 min)', IIF(@n = 0, 'OK', 'AVISO'), CAST(@n AS NVARCHAR(30)),
                           IIF(@n = 0, NULL, N'Revisar que Database Mail esté iniciado: EXEC msdb.dbo.sysmail_start_sp;'));
    SET @n = (SELECT COUNT(*) FROM mail.ENVIO WHERE ESTATUS IN ('ERROR', 'SIN_DESTINO') AND FECHA >= DATEADD(DAY, -7, SYSDATETIME()));
    INSERT INTO #r VALUES (N'Correo', N'Envíos de Banbaj con ERROR o SIN_DESTINO (7 días)', IIF(@n = 0, 'OK', 'FALLA'), CAST(@n AS NVARCHAR(30)),
                           IIF(@n = 0, NULL, N'SELECT TOP 20 PLANTILLA, ESTATUS, ERROR, FECHA FROM mail.ENVIO WHERE ESTATUS <> ''ENVIADO'' ORDER BY ID DESC;. SIN_DESTINO = la lista de esa plantilla no tiene destinatarios (ver abajo); ERROR = falló Database Mail (ver el renglón de correos fallidos).'));
    INSERT INTO #r
    SELECT N'Correo', CONCAT(N'Lista sin destinatarios vigentes: ', l.CODIGO), 'AVISO', NULL,
           CONCAT(N'Sus correos no se mandan. EXEC mail.sp_destinatario_alta ''', l.CODIGO, N''', ''nombre@sertecdf.mx''; (@tipo = ''CC'' para copia)')
    FROM mail.LISTA l
    WHERE l.CLIENTE = @cliente AND l.ACTIVO = 1
      AND NOT EXISTS (SELECT 1 FROM mail.DESTINATARIO d WHERE d.LISTA = l.CODIGO AND d.ACTIVO = 1
                        AND d.VIGENTE_DESDE <= CAST(GETDATE() AS DATE) AND (d.VIGENTE_HASTA IS NULL OR d.VIGENTE_HASTA >= CAST(GETDATE() AS DATE)));

    /* ---------------- 7. Jobs ---------------- */
    SET @paso = N'7. Jobs';
    INSERT INTO #r
    SELECT N'Jobs', CONCAT(N'Job ', j.NOMBRE),
           CASE WHEN sj.job_id IS NULL OR sj.enabled = 0 THEN 'FALLA' WHEN h.run_status = 0 THEN 'FALLA' WHEN ISNULL(s.HABILITADO, 0) = 0 THEN 'FALLA' ELSE 'OK' END,
           CASE WHEN sj.job_id IS NULL THEN N'no existe'
                ELSE CONCAT(IIF(sj.enabled = 1, N'habilitado', N'DESHABILITADO'), N' · última: ',
                            ISNULL(CASE h.run_status WHEN 1 THEN N'OK' WHEN 0 THEN N'ERROR' WHEN 3 THEN N'cancelada' ELSE N'—' END, N'nunca'),
                            ISNULL(CONCAT(N' ', msdb.dbo.agent_datetime(h.run_date, h.run_time)), N''),
                            ISNULL(CONCAT(N' · siguiente: ', IIF(s.SIGUIENTE > 0, CONVERT(NVARCHAR(30), msdb.dbo.agent_datetime(s.SIGUIENTE, s.HORA), 120), NULL)), N'')) END,
           CASE WHEN sj.job_id IS NULL THEN N'Correr sql/instalacion/02_crear_job_486.sql.'
                WHEN sj.enabled = 0 OR ISNULL(s.HABILITADO, 0) = 0 THEN N'Habilitar el job y su programación (o apagar el modo de prueba, que los deshabilita).'
                WHEN h.run_status = 0 THEN CONCAT(N'Último error: SELECT TOP 10 step_name, message FROM msdb.dbo.sysjobhistory WHERE job_id = ''', sj.job_id,
                                                  N''' ORDER BY instance_id DESC;. El nombre del paso dice cuál falló (1 Actualizacion … 6 Cierre); el detalle está en la bitácora de la corrida (bloque Operación).') END
    FROM (VALUES (N'Banbaj 486 diario'), (N'Banbaj 486 ladas'), (N'Banbaj 486 mantenimiento'), (N'Banbaj 486 respaldo'), (N'Banbaj 486 respaldo log'), (N'Banbaj 486 administrador BD')) j(NOMBRE)
    LEFT JOIN msdb.dbo.sysjobs sj ON sj.name = j.NOMBRE
    OUTER APPLY (SELECT TOP (1) run_status, run_date, run_time FROM msdb.dbo.sysjobhistory WHERE job_id = sj.job_id AND step_id = 0 ORDER BY instance_id DESC) h
    OUTER APPLY (SELECT MAX(CAST(sc.enabled AS INT)) AS HABILITADO, MAX(js.next_run_date) AS SIGUIENTE, MAX(js.next_run_time) AS HORA
                 FROM msdb.dbo.sysjobschedules js JOIN msdb.dbo.sysschedules sc ON sc.schedule_id = js.schedule_id WHERE js.job_id = sj.job_id) s;

    /* ---------------- 8. Operación ---------------- */
    SET @paso = N'8. Operación';
    INSERT INTO #r
    SELECT N'Operación', CONCAT(N'Corrida ', ID_CORRIDA, N' (', PROCESO, N') en proceso desde ', CONVERT(NVARCHAR(16), INICIO, 120)),
           IIF(DATEDIFF(MINUTE, INICIO, SYSDATETIME()) > 120, 'FALLA', 'AVISO'), NULL,
           N'Si se quedó colgada, bloquea los demás procesos del DAT: EXEC ops.sp_corrida_finalizar <id>, ''ERROR'', N''Se quedó colgada'';'
    FROM ops.CORRIDA WHERE CLIENTE = @cliente AND ESTATUS = 'EN_PROCESO';
    SET @n = (SELECT COUNT(*) FROM ops.CORRIDA WHERE CLIENTE = @cliente AND ESTATUS IN ('ERROR', 'CANCELADA') AND PROCESO <> 'PRUEBA' AND INICIO >= DATEADD(DAY, -7, SYSDATETIME()));
    INSERT INTO #r VALUES (N'Operación', N'Corridas en ERROR o CANCELADA (7 días)', IIF(@n = 0, 'OK', 'AVISO'), CAST(@n AS NVARCHAR(30)),
                           IIF(@n = 0, NULL, N'SELECT ID_CORRIDA, PROCESO, ESTATUS, MENSAJE FROM ops.CORRIDA WHERE ESTATUS IN (''ERROR'', ''CANCELADA'') ORDER BY ID_CORRIDA DESC;. CANCELADA = la detuvo una validación: el correo VALIDACION_ENTRADA_486 dice qué corregir. ERROR = ver los pasos con error de abajo. Ya corregido, correr a mano: EXEC ops.sp_actualizacion_486 @fecha = ''AAAA-MM-DD''; o EXEC ops.sp_asignacion_486 @fecha = ''AAAA-MM-DD'';'));
    SET @n = (SELECT COUNT(*) FROM ops.BITACORA WHERE PASO = 'RETROCESO AUTOMATICO' AND ESTATUS = 'ERROR' AND FECHA >= DATEADD(DAY, -30, SYSDATETIME()));
    INSERT INTO #r VALUES (N'Operación', N'Retrocesos automáticos fallidos (30 días)', IIF(@n = 0, 'OK', 'FALLA'), CAST(@n AS NVARCHAR(30)),
                           IIF(@n = 0, NULL, N'El DAT pudo quedar a medias: revisar y revertir a mano con ops.sp_revertir_corrida.'));
    DECLARE @pasos TABLE (ORDEN INT, PASO NVARCHAR(100));
    INSERT INTO #r
    OUTPUT inserted.ORDEN, REPLACE(inserted.REVISION, N'Paso con ERROR (7 días): ', N'') INTO @pasos (ORDEN, PASO)
    SELECT TOP (10) N'Operación', CONCAT(N'Paso con ERROR (7 días): ', PASO), 'FALLA', CONCAT(COUNT(*), N' veces, última corrida ', MAX(ID_CORRIDA)),
           LEFT(CONCAT(NULLIF(ops.fn_diagnostico_ayuda(MAX(MENSAJE)), N'') + N' · ', MAX(MENSAJE),
                       N' · Toda la corrida: SELECT PASO, ESTATUS, MENSAJE FROM ops.BITACORA WHERE ID_CORRIDA = ', MAX(ID_CORRIDA), N' ORDER BY ID;'), 2000)
    FROM ops.BITACORA b
    WHERE ESTATUS = 'ERROR' AND FECHA >= DATEADD(DAY, -7, SYSDATETIME()) AND PASO NOT IN ('RETROCESO AUTOMATICO', 'CORRIDA')
      AND EXISTS (SELECT 1 FROM ops.CORRIDA c WHERE c.ID_CORRIDA = b.ID_CORRIDA AND c.CLIENTE = @cliente)
    GROUP BY PASO ORDER BY COUNT(*) DESC;
    INSERT INTO #e
    SELECT p.ORDEN, CONCAT(N'Último error de ', p.PASO, N' (corrida ', u.ID_CORRIDA, N', ', CONVERT(NVARCHAR(19), u.FECHA, 120), N'): ', u.MENSAJE)
    FROM @pasos p
    CROSS APPLY (SELECT TOP (1) b.ID_CORRIDA, b.FECHA, b.MENSAJE FROM ops.BITACORA b
                 WHERE b.PASO = p.PASO AND b.ESTATUS = 'ERROR' AND EXISTS (SELECT 1 FROM ops.CORRIDA c WHERE c.ID_CORRIDA = b.ID_CORRIDA AND c.CLIENTE = @cliente)
                 ORDER BY b.ID DESC) u;

    /* ---------------- 8d. CYBER: errores y avisos recientes ---------------- */
    /* Todo lo que va a CYBER (scripts de la actualización y del retiro, arribo, teléfonos, correos, verificación, conciliación)
       con su último mensaje completo (columna ERROR_COMPLETO) y qué hacer según el código de Oracle. */
    SET @paso = N'8d. CYBER: errores y avisos recientes';
    DECLARE @dias_cy INT = 7;
    DECLARE @cy TABLE (ORDEN INT, REVISION NVARCHAR(200), RESULTADO VARCHAR(10), PASO NVARCHAR(100) NULL, ESTATUS VARCHAR(10) NULL);
    INSERT INTO #r
    OUTPUT inserted.ORDEN, inserted.REVISION, inserted.RESULTADO INTO @cy (ORDEN, REVISION, RESULTADO)
    SELECT N'CYBER', CONCAT(CASE x.ESTATUS WHEN 'ERROR' THEN N'Error' ELSE N'Aviso' END, N' en ', x.PASO, N' (', @dias_cy, N' días)'),
           IIF(x.ESTATUS = 'ERROR', 'FALLA', 'AVISO'),
           CONCAT(x.VECES, N' veces · última ', CONVERT(NVARCHAR(16), x.ULT_FECHA, 120), N' · corrida ', x.ULT_CORRIDA),
           LEFT(CONCAT(NULLIF(ops.fn_diagnostico_ayuda(x.ULT_MSG), N'') + N' · ', N'Último mensaje: ', x.ULT_MSG,
                       N' · Toda la corrida: SELECT PASO, ESTATUS, MENSAJE FROM ops.BITACORA WHERE ID_CORRIDA = ', x.ULT_CORRIDA, N' ORDER BY ID;'), 2000)
    FROM (SELECT b.PASO, b.ESTATUS, COUNT(*) AS VECES, MAX(b.ID) AS ULT_ID
          FROM ops.BITACORA b
          WHERE b.ESTATUS IN ('ERROR', 'AVISO') AND b.FECHA >= DATEADD(DAY, -@dias_cy, SYSDATETIME())
            AND (b.PASO LIKE N'%CYBER%' OR b.PASO LIKE N'ARRIBO%' OR b.PASO LIKE N'TEL %' OR b.PASO LIKE N'MAIL %'
                 OR b.MENSAJE LIKE N'%ORA-%' OR b.MENSAJE LIKE N'%OraOLEDB%' OR b.MENSAJE LIKE N'%servidor vinculado%' OR b.MENSAJE LIKE N'%linked server%')
            AND EXISTS (SELECT 1 FROM ops.CORRIDA c WHERE c.ID_CORRIDA = b.ID_CORRIDA AND c.CLIENTE = @cliente)
          GROUP BY b.PASO, b.ESTATUS) g
    CROSS APPLY (SELECT g.PASO, g.ESTATUS, g.VECES, u.FECHA AS ULT_FECHA, u.ID_CORRIDA AS ULT_CORRIDA, u.MENSAJE AS ULT_MSG
                 FROM ops.BITACORA u WHERE u.ID = g.ULT_ID) x
    ORDER BY CASE x.ESTATUS WHEN 'ERROR' THEN 0 ELSE 1 END, x.ULT_FECHA DESC;
    /* "Error en <PASO> (7 días)" -> PASO */
    UPDATE @cy SET ESTATUS = IIF(RESULTADO = 'FALLA', 'ERROR', 'AVISO'),
                   PASO = SUBSTRING(REVISION, CHARINDEX(N' en ', REVISION) + 4, LEN(REVISION) - CHARINDEX(N'(', REVERSE(REVISION)) - CHARINDEX(N' en ', REVISION) - 4);
    IF NOT EXISTS (SELECT 1 FROM @cy)
        INSERT INTO #r VALUES (N'CYBER', CONCAT(N'Errores al ejecutar o consultar en CYBER (', @dias_cy, N' días)'), 'OK', N'ninguno', NULL);
    INSERT INTO #e
    SELECT c.ORDEN, CONCAT(N'Últimos mensajes de ', c.PASO, N':', @crlf,
                           (SELECT STRING_AGG(CAST(CONCAT(N'  corrida ', t.ID_CORRIDA, N', ', CONVERT(NVARCHAR(19), t.FECHA, 120), N', ', ISNULL(t.USUARIO, N''), N': ', t.MENSAJE) AS NVARCHAR(MAX)), @crlf)
                            FROM (SELECT TOP (3) b.ID_CORRIDA, b.FECHA, b.USUARIO, b.MENSAJE FROM ops.BITACORA b
                                  WHERE b.PASO = c.PASO AND b.ESTATUS = c.ESTATUS AND b.FECHA >= DATEADD(DAY, -@dias_cy, SYSDATETIME())
                                    AND EXISTS (SELECT 1 FROM ops.CORRIDA k WHERE k.ID_CORRIDA = b.ID_CORRIDA AND k.CLIENTE = @cliente)
                                  ORDER BY b.ID DESC) t))
    FROM @cy c;
    /* Scripts de la corrida que no se terminaron de ejecutar en CYBER: qué correr a mano */
    INSERT INTO #r
    SELECT N'CYBER', CONCAT(N'Script ', s.SCRIPT, N' de la corrida ', s.ID_CORRIDA, N' sin ejecutar bien en CYBER'), 'FALLA',
           CONCAT(COUNT(*), N' sentencias'),
           CONCAT(N'Revisa el error de arriba y córrelo a mano: EXEC ops.sp_cyber_ejecutar ', s.ID_CORRIDA, N', ''', s.SCRIPT, N'''; y después EXEC ops.sp_cyber_verificar ', s.ID_CORRIDA, N';')
    FROM ops.CYBER_SCRIPT s
    JOIN ops.CORRIDA c ON c.ID_CORRIDA = s.ID_CORRIDA AND c.CLIENTE = @cliente AND c.INICIO >= DATEADD(DAY, -@dias_cy, SYSDATETIME())
    WHERE EXISTS (SELECT 1 FROM ops.BITACORA b WHERE b.ID_CORRIDA = s.ID_CORRIDA AND b.ESTATUS = 'ERROR'
                    AND b.PASO = CASE WHEN s.SCRIPT = 'RETIRO' THEN 'RETIRO CYBER' ELSE 'ACT CYBER ' + s.SCRIPT END)
      AND NOT EXISTS (SELECT 1 FROM ops.BITACORA b WHERE b.ID_CORRIDA = s.ID_CORRIDA AND b.ESTATUS = 'OK'
                        AND b.PASO = CASE WHEN s.SCRIPT = 'RETIRO' THEN 'RETIRO CYBER' ELSE 'ACT CYBER ' + s.SCRIPT END)
    GROUP BY s.ID_CORRIDA, s.SCRIPT;

    /* ---------------- 8b. Fechas de la primera asignación del mes (por base maestra) ---------------- */
    SET @paso = N'8b. Fechas de la primera asignación del mes (por base maestra)';
    DECLARE @fm_on BIT = IIF(ISNULL(cfg.fn_param(@cliente, 'ASIG_FECHAS_INICIO_MES'), N'1') = N'1', 1, 0),
            @fm_ini DATE = DATEFROMPARTS(YEAR(GETDATE()), MONTH(GETDATE()), 1);
    INSERT INTO #r VALUES (N'Asignación', N'Fechas del día en la primera asignación del mes (ASIG_FECHAS_INICIO_MES)', IIF(@fm_on = 1, 'OK', 'AVISO'),
                           IIF(@fm_on = 1, N'Encendido', N'Apagado'),
                           IIF(@fm_on = 1, NULL, N'Apagado, las existentes conservan FE_ASIG y FE_REC. Encender: UPDATE cfg.PARAMETRO SET VALOR = N''1'' WHERE CLIENTE = ''486'' AND CLAVE = ''ASIG_FECHAS_INICIO_MES'';'));
    INSERT INTO #r
    SELECT N'Asignación', CONCAT(N'Primera asignación de este mes: ', a.SEGMENTO2), 'OK',
           CASE WHEN p.ID_CORRIDA IS NOT NULL
                THEN CONCAT(N'Corrida ', p.ID_CORRIDA, N' del ', CONVERT(NVARCHAR(10), p.FECHA_PROCESO, 120), N' · ',
                            (SELECT COUNT_BIG(*) FROM dat.DAT_486 d WHERE d.CLIENTE = @cliente AND d.SEGMENTO2 = a.SEGMENTO2 AND d.FE_REC = p.FECHA_PROCESO), N' cuentas con esa FE_REC')
                WHEN m.N > 0
                THEN CONCAT(N'Ya pasó: el DAT tiene ', m.N, N' cuentas con FE_ASIG de este mes (desde ', CONVERT(NVARCHAR(10), m.DESDE, 120), N')')
                ELSE N'Aún no llega este mes' END,
           CASE WHEN p.ID_CORRIDA IS NULL AND ISNULL(m.N, 0) = 0
                THEN N'La siguiente asignación que traiga esta base pondrá FE_ASIG y FE_REC del día (solo a las cuentas de esta base; las demás bases no se tocan).'
                WHEN p.ID_CORRIDA IS NULL
                THEN N'Las siguientes asignaciones de este mes no cambian FE_ASIG ni FE_REC de las existentes.' END
    FROM (SELECT DISTINCT SEGMENTO2 FROM cfg.ARCHIVO WHERE CLIENTE = @cliente AND PROCESO = 'ASIG' AND ACTIVO = 1 AND SEGMENTO2 IS NOT NULL) a
    OUTER APPLY (SELECT TOP (1) c.ID_CORRIDA, c.FECHA_PROCESO
                 FROM ops.CORRIDA c
                 JOIN ops.ARCHIVO_CARGADO ac ON ac.ID_CORRIDA = c.ID_CORRIDA AND ac.ESTATUS = 'CARGADO'
                 JOIN cfg.ARCHIVO x ON x.ID_ARCHIVO = ac.ID_ARCHIVO AND x.PROCESO = 'ASIG' AND x.SEGMENTO2 = a.SEGMENTO2
                 WHERE c.CLIENTE = @cliente AND c.PROCESO = 'ASIG' AND c.ESTATUS = 'OK' AND c.FECHA_PROCESO >= @fm_ini
                 ORDER BY c.FECHA_PROCESO, c.ID_CORRIDA) p
    OUTER APPLY (SELECT COUNT_BIG(*) AS N, MIN(d.FE_ASIG) AS DESDE FROM dat.DAT_486 d
                 WHERE d.CLIENTE = @cliente AND d.SEGMENTO2 = a.SEGMENTO2 AND d.FE_ASIG >= @fm_ini AND d.FE_ASIG <= CAST(GETDATE() AS DATE)) m
    ORDER BY a.SEGMENTO2;

    /* ---------------- 8c. Saldos de temporada (descuentos navideños, sql/24) ---------------- */
    SET @paso = N'8c. Saldos de temporada';
    DECLARE @tm_on BIT = IIF(ISNULL(cfg.fn_param(@cliente, 'SALDOS_TEMPORADA'), N'0') = N'1', 1, 0),
            @tm_meses NVARCHAR(200) = UPPER(REPLACE(ISNULL(NULLIF(cfg.fn_param(@cliente, 'SALDOS_TEMPORADA_MESES'), N''), N'NOVIEMBRE,DICIEMBRE,ENERO,FEBRERO'), N' ', N'')),
            @tm_mes NVARCHAR(12) = cfg.fn_mes_nombre(CAST(GETDATE() AS DATE));
    DECLARE @tm_en BIT = IIF(EXISTS (SELECT 1 FROM STRING_SPLIT(@tm_meses, N',') WHERE value = @tm_mes), 1, 0);
    INSERT INTO #r VALUES (N'Asignación', N'Saldos de temporada (SALDOS_TEMPORADA)',
                           CASE WHEN @tm_on = 1 AND @tm_en = 0 THEN 'AVISO' ELSE 'OK' END,
                           CONCAT(IIF(@tm_on = 1, N'Encendida', N'Apagada'), N' · meses ', @tm_meses, N' · hoy es ', @tm_mes,
                                  IIF(@tm_en = 1, N' (mes de temporada)', N' (fuera de temporada)')),
                           CASE WHEN @tm_on = 1 AND @tm_en = 0
                                THEN N'Ya terminó la temporada: UPDATE cfg.PARAMETRO SET VALOR = N''0'' WHERE CLIENTE = ''486'' AND CLAVE = ''SALDOS_TEMPORADA'';'
                                WHEN @tm_on = 0 AND @tm_en = 1
                                THEN N'Es mes de temporada y está apagada. Si el banco ya manda los descuentos por mes: UPDATE cfg.PARAMETRO SET VALOR = N''1'' WHERE CLIENTE = ''486'' AND CLAVE = ''SALDOS_TEMPORADA'';' END);
    INSERT INTO #r
    SELECT N'Asignación', CONCAT(N'Saldos de temporada, última base: ', t.CODIGO), 'OK',
           LEFT(CONCAT(N'Corrida ', t.ID_CORRIDA, N' (', t.MES, N'): SALDO1 = "', t.COLUMNA_SALDO1, N'", SALDO2 = ', ISNULL(N'"' + t.COLUMNA_SALDO2 + N'"', N'0'), N', SALDO3 = 0'), 400),
           NULL
    FROM (SELECT x.*, ROW_NUMBER() OVER (PARTITION BY x.CODIGO ORDER BY x.ID_CORRIDA DESC) AS RN
          FROM ops.TEMPORADA_SALDOS x JOIN ops.CORRIDA c ON c.ID_CORRIDA = x.ID_CORRIDA
          WHERE c.CLIENTE = @cliente AND c.ESTATUS = 'OK' AND c.PROCESO = 'ASIG') t
    WHERE t.RN = 1 AND @tm_on = 1;

    /* ---------------- 9. Configuración y datos ---------------- */
    SET @paso = N'9. Configuración y datos';
    INSERT INTO #r
    SELECT N'Datos', REVISION, IIF(N >= MINIMO, 'OK', CASE WHEN GRAVE = 1 THEN 'FALLA' ELSE 'AVISO' END), CAST(N AS NVARCHAR(30)), IIF(N >= MINIMO, NULL, QUE)
    FROM (VALUES
        (N'Plan de numeración (cfg.PLAN_NUMERACION, rangos)', (SELECT COUNT_BIG(*) FROM cfg.PLAN_NUMERACION), 1, 1, N'Sin plan todos los teléfonos salen como fijos: EXEC ops.sp_telefonos_refrescar_cyber;'),
        (N'Ladas válidas (cfg.PHNVAL)', (SELECT COUNT_BIG(*) FROM cfg.PHNVAL), 1, 1, N'EXEC ops.sp_phnval_actualizar; (lo hace el job de ladas el día 1).'),
        (N'Quejas de teléfonos leídas de CYBER (cfg.TEL_QUEJA_CYBER)', (SELECT COUNT_BIG(*) FROM cfg.TEL_QUEJA_CYBER), 1, 0, N'Con el vínculo listo: EXEC ops.sp_telefonos_refrescar_cyber;'),
        (N'Consecutivo de folios', (SELECT COUNT_BIG(*) FROM dat.FOLIO_CONSECUTIVO WHERE CLIENTE = @cliente), 1, 1, N'Sin consecutivo la asignación no corre: migrar CONSECUTIVO.'),
        (N'Cuentas en el DAT', (SELECT COUNT_BIG(*) FROM dat.DAT_486 WHERE CLIENTE = @cliente), 1, 0, N'DAT vacío: falta la migración.'),
        (N'Respaldos para el retroceso', (SELECT COUNT_BIG(*) FROM ops.RESPALDO_CONTROL WHERE CLIENTE = @cliente), 1, 0, N'Normal antes de la primera corrida: se crean solos con cada una.')) v(REVISION, N, MINIMO, GRAVE, QUE);
    INSERT INTO #r
    SELECT N'Datos', REVISION, IIF(N = 0, 'OK', 'FALLA'), CAST(N AS NVARCHAR(30)), IIF(N = 0, NULL, QUE)
    FROM (VALUES
        (N'Cuentas del DAT sin riesgo (llave)', (SELECT COUNT_BIG(*) FROM dat.DAT_486 WHERE CLIENTE = @cliente AND NULLIF(LTRIM(RTRIM(RIESGO)), '') IS NULL), N'La llave única no puede estar vacía.'),
        (N'Riesgos repetidos en el DAT', (SELECT COUNT_BIG(*) FROM (SELECT RIESGO FROM dat.DAT_486 WHERE CLIENTE = @cliente GROUP BY RIESGO HAVING COUNT(*) > 1) x), N'La llave única no puede repetirse.'),
        (N'Cuentas TDC sin CTA_BANCO (no pasaron a la llave por riesgo)', (SELECT COUNT_BIG(*) FROM dat.DAT_486 WHERE CLIENTE = @cliente AND SEGMENTO2 = 'TDC' AND CTA_BANCO IS NULL), N'EXEC ops.sp_llave_riesgo_migrar @confirmar = 1;'),
        (N'Cuentas con CUENTA distinta de la cuenta creada (CTA_BANCO)', (SELECT COUNT_BIG(*) FROM dat.DAT_486 WHERE CLIENTE = @cliente AND NULLIF(LTRIM(RTRIM(CTA_BANCO)), '') IS NOT NULL AND CUENTA <> LEFT(CTA_BANCO, 20)), N'Corre sql/05_tabla_dat_486.sql: pasa la llave a RIESGO y deja en CUENTA la cuenta creada.')) v(REVISION, N, QUE);
    INSERT INTO #r
    SELECT N'Parámetros', CONCAT(N'Modo de prueba: ', CLAVE), IIF(NULLIF(VALOR, N'') IS NULL OR VALOR = N'0', 'OK', 'AVISO'), NULLIF(VALOR, N''),
           IIF(NULLIF(VALOR, N'') IS NULL OR VALOR = N'0', NULL, N'Encendido: los correos van solo a la dirección de prueba y/o no se escribe en CYBER. Apagar con pruebas_entorno/08 al terminar las pruebas.')
    FROM cfg.PARAMETRO WHERE CLIENTE = @cliente AND CLAVE IN ('CORREO_PRUEBA_PARA', 'CYBER_SOLO_LECTURA');
    INSERT INTO #r
    SELECT N'Parámetros', N'Procesos automáticos encendidos (1) y apagados (0)', 'OK',
           LEFT(STRING_AGG(CAST(CONCAT(CLAVE, N'=', VALOR) AS NVARCHAR(MAX)), N', ') WITHIN GROUP (ORDER BY CLAVE), 400),
           N'En el paralelo, en 0 lo que escribe en CYBER; en producción, todos en 1.'
    FROM cfg.PARAMETRO WHERE CLIENTE = @cliente AND CLAVE LIKE N'%AUTOMATIC%';
    INSERT INTO #r
    SELECT N'Parámetros', N'Stores de CYBER que usa Banbaj', IIF(SUM(IIF(VALOR LIKE N'%BANBAJ%' OR CLAVE = 'CYBER_PROC_TEL_DEPURA', 1, 0)) = COUNT(*), 'OK', 'FALLA'),
           LEFT(STRING_AGG(CAST(CONCAT(CLAVE, N'=', VALOR) AS NVARCHAR(MAX)), N', '), 400),
           IIF(SUM(IIF(VALOR LIKE N'%BANBAJ%' OR CLAVE = 'CYBER_PROC_TEL_DEPURA', 1, 0)) = COUNT(*), NULL,
               N'Deben ser los stores nuevos de Banbaj: UPDATE cfg.PARAMETRO SET VALOR = N''RCVRY.JSP_CORREOS_486_BANBAJ'' WHERE CLIENTE = ''486'' AND CLAVE = ''CYBER_PROC_CORREOS''; UPDATE cfg.PARAMETRO SET VALOR = N''RCVRY.JSP_TEL_REMESA_486_BANBAJ'' WHERE CLIENTE = ''486'' AND CLAVE = ''CYBER_PROC_TELEFONOS'';')
    FROM cfg.PARAMETRO WHERE CLIENTE = @cliente AND CLAVE IN ('CYBER_PROC_CORREOS', 'CYBER_PROC_TELEFONOS', 'CYBER_PROC_TEL_DEPURA');

    END TRY
    BEGIN CATCH
        /* El diagnóstico mismo tronó: se entrega lo que alcanzó a revisar y dónde se detuvo */
        SET @err = CONCAT(N'Msg ', ERROR_NUMBER(), N', Nivel ', ERROR_SEVERITY(), N', Estado ', ERROR_STATE(), N', Procedimiento ', ISNULL(ERROR_PROCEDURE(), N'-'), N', Línea ', ERROR_LINE(), N': ', ERROR_MESSAGE());
        INSERT INTO #r VALUES (N'Diagnóstico', CONCAT(N'El diagnóstico se detuvo en: ', @paso), 'FALLA', NULL,
                               N'Lo de arriba sí se revisó. Pasa el resultado PARA_COPIAR para corregirlo.');
        INSERT INTO #e VALUES (SCOPE_IDENTITY(), @err);
    END CATCH;

    SELECT r.AREA, r.REVISION, r.RESULTADO, r.VALOR, r.QUE_HACER,
           (SELECT STRING_AGG(CAST(e.ERROR AS NVARCHAR(MAX)), @crlf) FROM #e e WHERE e.ORDEN = r.ORDEN) AS ERROR_COMPLETO
    FROM #r r ORDER BY r.ORDEN;
    SELECT CONCAT(SUM(IIF(RESULTADO = 'OK', 1, 0)), N' OK · ', SUM(IIF(RESULTADO = 'AVISO', 1, 0)), N' avisos · ', SUM(IIF(RESULTADO = 'FALLA', 1, 0)), N' fallas') AS RESUMEN FROM #r;

    /* Todo en un texto para copiar y pegar: servidor, versión y cada AVISO/FALLA con su error completo */
    DECLARE @nl NCHAR(2) = NCHAR(13) + NCHAR(10), @copiar NVARCHAR(MAX), @pos INT = 1,
            @sep_err NVARCHAR(40) = NCHAR(13) + NCHAR(10) + N'  Error completo: ';
    SELECT r.ORDEN,
           CAST(CONCAT(@nl, N'>> ', r.RESULTADO, N' · ', r.AREA, N' · ', r.REVISION,
                       CASE WHEN r.VALOR IS NOT NULL THEN CONCAT(@nl, N'  Valor: ', r.VALOR) END,
                       CASE WHEN r.QUE_HACER IS NOT NULL THEN CONCAT(@nl, N'  Qué hacer: ', r.QUE_HACER) END,
                       CASE WHEN e.ERRORES IS NOT NULL THEN CONCAT(@nl, N'  Error completo: ', e.ERRORES) END) AS NVARCHAR(MAX)) AS TEXTO
    INTO #copiar
    FROM #r r
    OUTER APPLY (SELECT STRING_AGG(CAST(x.ERROR AS NVARCHAR(MAX)), @sep_err) AS ERRORES FROM #e x WHERE x.ORDEN = r.ORDEN) e
    WHERE r.RESULTADO IN ('AVISO', 'FALLA');
    SET @copiar = CONCAT(N'=== Banbaj · diagnóstico ', CONVERT(NVARCHAR(19), SYSDATETIME(), 120), N' ===', @nl,
                         N'Servidor: ', @@SERVERNAME, N' · Base: ', DB_NAME(), N' · Usuario: ', SUSER_SNAME(), N' · Cliente: ', @cliente,
                         N' · @escribir = ', @escribir, N' · @cyber = ', @cyber, @nl,
                         N'Versión: ', REPLACE(REPLACE(@@VERSION, NCHAR(10), N' '), NCHAR(13), N''), @nl,
                         (SELECT CONCAT(SUM(IIF(RESULTADO = 'OK', 1, 0)), N' OK · ', SUM(IIF(RESULTADO = 'AVISO', 1, 0)), N' avisos · ', SUM(IIF(RESULTADO = 'FALLA', 1, 0)), N' fallas') FROM #r), @nl,
                         ISNULL((SELECT STRING_AGG(CAST(t.TEXTO AS NVARCHAR(MAX)), @nl) WITHIN GROUP (ORDER BY t.ORDEN) FROM #copiar t), CONCAT(@nl, N'Sin avisos ni fallas.')));
    SELECT @copiar AS PARA_COPIAR;
    /* Pestaña Mensajes: un PRINT por renglón (algunos clientes, como sqlcmd por ODBC, cortan cada
       mensaje cerca de 1 KB); un renglón muy largo se manda en partes de 300 caracteres */
    DECLARE @fin INT, @linea NVARCHAR(MAX);
    SET @copiar = REPLACE(@copiar, NCHAR(13), N'');
    WHILE @pos <= LEN(@copiar) + 1
    BEGIN
        SET @fin = CHARINDEX(NCHAR(10), @copiar, @pos);
        IF @fin = 0 SET @fin = LEN(@copiar) + 1;
        SET @linea = SUBSTRING(@copiar, @pos, @fin - @pos);
        IF @linea = N'' PRINT N' ';
        WHILE LEN(@linea) > 0
        BEGIN
            PRINT LEFT(@linea, 300);
            SET @linea = CASE WHEN LEN(@linea) > 300 THEN N'    ' + SUBSTRING(@linea, 301, LEN(@linea)) ELSE N'' END;
        END;
        SET @pos = @fin + 1;
    END;
END;
GO
