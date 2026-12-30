USE [BNABAJ_486];
GO
/* =====================================================================
   Banbaj · 66 Administración de la base (diciembre 2026)
   ---------------------------------------------------------------------
   Espacio:   D: tiene 400 GB y lo comparten los respaldos, los archivos de salida de cada corrida y la prueba de
              restauración. ops.fn_espacio_libre_gb mide lo libre de la unidad de una ruta.
   Respaldos: completo diario (ops.sp_respaldar_bd, sql/64) que antes de respaldar revisa que quepa; respaldo del log
              cada hora (ops.sp_respaldar_log) para poder regresar a cualquier hora (con modelo de recuperación FULL,
              sql/instalacion/12_administracion_bd.sql). ops.sp_comandos_restaurar arma los RESTORE hasta una hora.
   Salud:     job propio "Banbaj 486 administrador BD" (ops.sp_administracion_bd, diario 05:00): ops.sp_revision_dba
              (archivos, crecimiento, log, VLF, espacio, respaldos, tablas, índices, opciones, Agente y jobs) y, los
              domingos, ops.sp_mantener_indices.
   Vigilancia: ops.sp_vigilar_job avisa si el Agente de SQL Server está detenido o el job diario dejó de correr.
              Lo llama el Programador de tareas de Windows (tools/vigilar_job_486.cmd), porque si el Agente se
              detiene ningún job corre; Database Mail sí funciona sin el Agente.
   ===================================================================== */

/* ---------- Respaldo del log ---------- */
/* Cada hora (job "Banbaj 486 respaldo log"): BACKUP LOG en <RESPALDO_BD_RUTA>\LOG\, verificado, y se borran los .trn de
   más de RESPALDO_BD_DIAS_GUARDAR días. Con modelo SIMPLE no hace nada (el respaldo de log no existe en ese modelo). */
CREATE OR ALTER PROCEDURE ops.sp_respaldar_log
    @resultado NVARCHAR(400) = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @ruta NVARCHAR(400) = ISNULL(NULLIF(LTRIM(RTRIM(cfg.fn_param('486', 'RESPALDO_BD_RUTA'))), N''), N'D:\Respaldos_BD_BNBJ\'),
            @guardar INT = ISNULL(TRY_CONVERT(INT, cfg.fn_param('486', 'RESPALDO_BD_DIAS_GUARDAR')), 14),
            @sep NCHAR(1), @archivo NVARCHAR(500), @sql NVARCHAR(MAX), @comp NVARCHAR(30), @det NVARCHAR(1000), @corte DATETIME,
            @c INT = ISNULL((SELECT MAX(ID_CORRIDA) FROM ops.CORRIDA WHERE CLIENTE = '486'), 0);
    IF ISNULL(cfg.fn_param('486', 'RESPALDO_LOG'), '1') <> '1'
    BEGIN
        SET @resultado = N'RESPALDO DE LOG APAGADO';
        RETURN;
    END;
    IF (SELECT recovery_model_desc FROM sys.databases WHERE database_id = DB_ID()) = 'SIMPLE'
    BEGIN
        SET @resultado = N'MODELO SIMPLE: sin respaldo de log (ver sql/instalacion/12_administracion_bd.sql)';
        RETURN;
    END;
    IF NOT EXISTS (SELECT 1 FROM msdb.dbo.backupset WHERE database_name = DB_NAME() AND type = 'D')
    BEGIN
        SET @resultado = N'SIN RESPALDO COMPLETO: primero EXEC ops.sp_respaldar_bd;';
        RETURN;
    END;
    IF @guardar < 3 SET @guardar = 3;
    SET @sep = CASE WHEN @ruta LIKE N'%/%' THEN N'/' ELSE N'\' END;
    IF RIGHT(@ruta, 1) <> @sep SET @ruta += @sep;
    SET @ruta += N'LOG' + @sep;
    SET @archivo = CONCAT(@ruta, DB_NAME(), N'_LOG_', FORMAT(SYSDATETIME(), 'yyyyMMdd_HHmm'), N'.trn');
    SET @comp = CASE WHEN CAST(SERVERPROPERTY('EngineEdition') AS INT) = 4 THEN N'' ELSE N', COMPRESSION' END;
    BEGIN TRY
        EXEC master.dbo.xp_create_subdir @ruta;
        SET @sql = N'BACKUP LOG ' + QUOTENAME(DB_NAME()) + N' TO DISK = N''' + REPLACE(@archivo, N'''', N'''''') + N''' WITH INIT, CHECKSUM' + @comp + N';';
        EXEC (@sql);
        SET @sql = N'RESTORE VERIFYONLY FROM DISK = N''' + REPLACE(@archivo, N'''', N'''''') + N''' WITH CHECKSUM;';
        EXEC (@sql);
        SET @corte = DATEADD(DAY, -@guardar, GETDATE());
        BEGIN TRY
            EXEC master.sys.xp_delete_file 0, @ruta, N'trn', @corte, 0;
        END TRY
        BEGIN CATCH
        END CATCH;
        SET @resultado = LEFT(N'RESPALDO DE LOG OK: ' + @archivo, 400);
    END TRY
    BEGIN CATCH
        SET @det = LEFT(CONCAT(N'No se pudo respaldar el log en ', @ruta, N': ', ERROR_MESSAGE()), 1000);
        INSERT INTO ops.MANTENIMIENTO (REVISION, RESULTADO, DETALLE) VALUES (N'Respaldo del log', 'FALLA', @det);
        IF @c > 0
        BEGIN
            EXEC ops.sp_log @c, 'RESPALDO LOG', 'ERROR', NULL, @det;
            BEGIN TRY
                EXEC mail.sp_hallazgo @c, N'Respaldo del log con error', @det,
                     N'Sin respaldo del log, el archivo de log de la base crece hasta llenar el disco. Revisar espacio y permisos en RESPALDO_BD_RUTA y correr EXEC ops.sp_respaldar_log;';
            END TRY
            BEGIN CATCH
            END CATCH;
        END;
        SET @resultado = LEFT(N'RESPALDO DE LOG CON ERROR: ' + @det, 400);
    END CATCH;
END;
GO

/* Comandos para restaurar la base hasta una hora (no ejecuta nada): el último respaldo completo antes de @hasta y los
   respaldos de log que siguen, con STOPAT en el último. De fábrica restaura en otra base (<base>_RESTAURADA) para
   revisar y copiar lo que haga falta, sin tocar la de producción. */
CREATE OR ALTER PROCEDURE ops.sp_comandos_restaurar
    @hasta   DATETIME2(0) = NULL,
    @destino SYSNAME      = NULL
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @full_id INT, @full_lsn NUMERIC(25,0), @full_ini DATETIME, @carp NVARCHAR(400), @bak NVARCHAR(400), @mv NVARCHAR(MAX), @n INT;
    SET @hasta = ISNULL(@hasta, SYSDATETIME());
    SET @destino = ISNULL(@destino, DB_NAME() + N'_RESTAURADA');
    SELECT TOP (1) @full_id = s.backup_set_id, @full_lsn = s.last_lsn, @full_ini = s.backup_start_date, @bak = f.physical_device_name
    FROM msdb.dbo.backupset s JOIN msdb.dbo.backupmediafamily f ON f.media_set_id = s.media_set_id
    WHERE s.database_name = DB_NAME() AND s.type = 'D' AND s.backup_finish_date <= @hasta
    ORDER BY s.backup_finish_date DESC;
    IF @full_id IS NULL THROW 50980, 'No hay un respaldo completo anterior a esa hora.', 1;
    SET @carp = LEFT(@bak, LEN(@bak) - CHARINDEX(CASE WHEN @bak LIKE N'%\%' THEN N'\' ELSE N'/' END, REVERSE(@bak)) + 1);
    SELECT @mv = STRING_AGG(CAST(CONCAT(N'MOVE N''', name, N''' TO N''', @carp, @destino, N'_', file_id, CASE type WHEN 1 THEN N'.ldf' ELSE N'.mdf' END, N'''') AS NVARCHAR(MAX)), N', ')
    FROM sys.database_files;
    CREATE TABLE #c (ORDEN INT IDENTITY(1,1), COMANDO NVARCHAR(MAX));
    INSERT INTO #c (COMANDO) VALUES (CONCAT(N'RESTORE DATABASE ', QUOTENAME(@destino), N' FROM DISK = N''', @bak, N''' WITH ', @mv, N', NORECOVERY, REPLACE, STATS = 10;'));
    /* Logs: desde el que contiene el fin del completo hasta el primero que termina después de @hasta */
    SELECT s.backup_set_id, s.first_lsn, s.last_lsn, s.backup_finish_date, f.physical_device_name,
           ROW_NUMBER() OVER (ORDER BY s.first_lsn) AS N
    INTO #l
    FROM msdb.dbo.backupset s JOIN msdb.dbo.backupmediafamily f ON f.media_set_id = s.media_set_id
    WHERE s.database_name = DB_NAME() AND s.type = 'L' AND s.last_lsn > @full_lsn AND s.backup_start_date >= DATEADD(MINUTE, -1, @full_ini);
    SET @n = (SELECT MIN(N) FROM #l WHERE backup_finish_date >= @hasta);
    INSERT INTO #c (COMANDO)
    SELECT CONCAT(N'RESTORE LOG ', QUOTENAME(@destino), N' FROM DISK = N''', physical_device_name, N''' WITH NORECOVERY',
                  CASE WHEN N = @n THEN CONCAT(N', STOPAT = ''', CONVERT(CHAR(19), @hasta, 126), N'''') ELSE N'' END, N';')
    FROM #l WHERE @n IS NULL OR N <= @n ORDER BY N;
    INSERT INTO #c (COMANDO) VALUES (CONCAT(N'RESTORE DATABASE ', QUOTENAME(@destino), N' WITH RECOVERY;'));
    INSERT INTO #c (COMANDO) VALUES (CASE WHEN @n IS NULL AND EXISTS (SELECT 1 FROM #l)
                                          THEN N'-- Aviso: ningún respaldo de log llega hasta esa hora; se restaura hasta el último log (o espera al siguiente respaldo de log).'
                                          WHEN NOT EXISTS (SELECT 1 FROM #l) THEN N'-- Aviso: sin respaldos de log después del completo; queda como estaba al terminar el respaldo completo.'
                                          ELSE N'-- Revisar la base restaurada y copiar lo necesario; después: DROP DATABASE ' + QUOTENAME(@destino) + N';' END);
    SELECT ORDEN, COMANDO FROM #c ORDER BY ORDEN;
END;
GO

/* ---------- Revisión de la base como administrador ---------- */
CREATE OR ALTER PROCEDURE ops.sp_revision_dba
    @guardar BIT = 0          -- 1 = deja el resultado en ops.MANTENIMIENTO (lo hace el mantenimiento semanal)
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @min_gb DECIMAL(18,1) = ISNULL(TRY_CONVERT(DECIMAL(18,1), cfg.fn_param('486', 'ESPACIO_MIN_LIBRE_GB')), 50),
            @ruta NVARCHAR(400) = ISNULL(NULLIF(LTRIM(RTRIM(cfg.fn_param('486', 'RESPALDO_BD_RUTA'))), N''), N'D:\Respaldos_BD_BNBJ\'),
            @salida NVARCHAR(400) = ISNULL(cfg.fn_param('486', 'RUTA_SALIDA'), N'C:\Confidencial\BANBAJ\486\SALIDAS\'),
            @log_h INT = ISNULL(TRY_CONVERT(INT, cfg.fn_param('486', 'RESPALDO_LOG_MAX_HORAS')), 3),
            @full_dias INT = ISNULL(TRY_CONVERT(INT, cfg.fn_param('486', 'RESPALDO_BD_MAX_DIAS')), 7),
            @guardar_dias INT = ISNULL(TRY_CONVERT(INT, cfg.fn_param('486', 'RESPALDO_BD_DIAS_GUARDAR')), 14),
            @modelo NVARCHAR(60), @ult_full DATETIME, @ult_log DATETIME, @full_gb DECIMAL(18,2), @log_dia_gb DECIMAL(18,2), @libre DECIMAL(18,1),
            @base_gb DECIMAL(18,2), @vlf INT, @log_pct DECIMAL(9,1), @espera NVARCHAR(60);
    CREATE TABLE #r (O INT IDENTITY(1,1), AREA NVARCHAR(30), REVISION NVARCHAR(120), RESULTADO VARCHAR(6), VALOR NVARCHAR(1000), ACCION NVARCHAR(1000));

    /* Respaldos */
    SELECT @modelo = recovery_model_desc, @espera = log_reuse_wait_desc FROM sys.databases WHERE database_id = DB_ID();
    SELECT @ult_full = MAX(backup_finish_date) FROM msdb.dbo.backupset WHERE database_name = DB_NAME() AND type = 'D';
    SELECT @ult_log = MAX(backup_finish_date) FROM msdb.dbo.backupset WHERE database_name = DB_NAME() AND type = 'L';
    SELECT @full_gb = AVG(CAST(ISNULL(compressed_backup_size, backup_size) / 1073741824.0 AS DECIMAL(18,2)))
    FROM (SELECT TOP (7) compressed_backup_size, backup_size FROM msdb.dbo.backupset WHERE database_name = DB_NAME() AND type = 'D' ORDER BY backup_finish_date DESC) x;
    SELECT @log_dia_gb = CAST(SUM(ISNULL(compressed_backup_size, backup_size)) / 1073741824.0 / 7 AS DECIMAL(18,2))
    FROM msdb.dbo.backupset WHERE database_name = DB_NAME() AND type = 'L' AND backup_finish_date >= DATEADD(DAY, -7, GETDATE());
    INSERT INTO #r (AREA, REVISION, RESULTADO, VALOR, ACCION) VALUES
      (N'Respaldos', N'Modelo de recuperación', CASE WHEN @modelo = 'FULL' THEN 'OK' ELSE 'AVISO' END, @modelo,
       CASE WHEN @modelo <> 'FULL' THEN N'Con SIMPLE solo se puede regresar al respaldo de la noche anterior. Para regresar a cualquier hora: sql/instalacion/12_administracion_bd.sql.' END),
      (N'Respaldos', N'Último respaldo completo', CASE WHEN @ult_full >= DATEADD(DAY, -@full_dias, GETDATE()) THEN 'OK' ELSE 'FALLA' END,
       CASE WHEN @ult_full IS NULL THEN N'nunca' ELSE CONCAT(CONVERT(CHAR(16), @ult_full, 120), N' · ', @full_gb, N' GB promedio') END,
       CASE WHEN @ult_full IS NULL OR @ult_full < DATEADD(DAY, -@full_dias, GETDATE()) THEN N'Revisar el job "Banbaj 486 respaldo" y EXEC ops.sp_respaldar_bd;' END);
    IF @modelo = 'FULL'
        INSERT INTO #r (AREA, REVISION, RESULTADO, VALOR, ACCION) VALUES
          (N'Respaldos', N'Último respaldo del log', CASE WHEN @ult_log >= DATEADD(HOUR, -@log_h, GETDATE()) THEN 'OK' ELSE 'FALLA' END,
           CASE WHEN @ult_log IS NULL THEN N'nunca' ELSE CONCAT(CONVERT(CHAR(16), @ult_log, 120), N' · ', ISNULL(@log_dia_gb, 0), N' GB por día') END,
           CASE WHEN @ult_log IS NULL OR @ult_log < DATEADD(HOUR, -@log_h, GETDATE()) THEN N'Sin respaldo del log el log crece sin límite. Revisar el job "Banbaj 486 respaldo log".' END);

    /* Espacio: unidad de respaldos (D:), carpeta de salida y unidades de los archivos de la base */
    SET @libre = ops.fn_espacio_libre_gb(@ruta);
    SET @base_gb = (SELECT CAST(SUM(CAST(size AS BIGINT)) * 8 / 1048576.0 AS DECIMAL(18,2)) FROM sys.database_files);
    INSERT INTO #r (AREA, REVISION, RESULTADO, VALOR, ACCION)
    SELECT N'Espacio', CONCAT(N'Libre en la unidad de respaldos (', @ruta, N')'),
           CASE WHEN @libre IS NULL THEN 'AVISO' WHEN @libre < @min_gb THEN 'FALLA' ELSE 'OK' END,
           CASE WHEN @libre IS NULL THEN N'no se pudo medir'
                ELSE CONCAT(@libre, N' GB libres · respaldos de ', @guardar_dias, N' días ≈ ',
                            CAST(ISNULL(@full_gb, @base_gb / 3) * @guardar_dias + ISNULL(@log_dia_gb, 0) * @guardar_dias AS DECIMAL(18,1)),
                            N' GB · prueba de restauración ≈ ', @base_gb, N' GB (temporal)') END,
           CASE WHEN @libre < @min_gb THEN CONCAT(N'Quedan menos de ', @min_gb, N' GB (ESPACIO_MIN_LIBRE_GB). Bajar RESPALDO_BD_DIAS_GUARDAR o RETENCION_SALIDAS_DIAS, o liberar espacio en la unidad.') END;
    IF ops.fn_espacio_libre_gb(@salida) IS NOT NULL AND LEFT(@salida, 2) <> LEFT(@ruta, 2)
        INSERT INTO #r (AREA, REVISION, RESULTADO, VALOR, ACCION)
        SELECT N'Espacio', CONCAT(N'Libre en la unidad de salidas (', @salida, N')'),
               CASE WHEN ops.fn_espacio_libre_gb(@salida) < @min_gb THEN 'FALLA' ELSE 'OK' END, CONCAT(ops.fn_espacio_libre_gb(@salida), N' GB libres'), NULL;
    INSERT INTO #r (AREA, REVISION, RESULTADO, VALOR, ACCION)
    SELECT N'Espacio', CONCAT(N'Libre en ', v.volume_mount_point, N' (', STRING_AGG(CAST(f.name AS NVARCHAR(MAX)), N', '), N')'),
           CASE WHEN MIN(v.available_bytes) / 1073741824.0 < @min_gb / 2 THEN 'AVISO' ELSE 'OK' END,
           CONCAT(CAST(MIN(v.available_bytes) / 1073741824.0 AS DECIMAL(18,1)), N' GB libres de ', CAST(MIN(v.total_bytes) / 1073741824.0 AS DECIMAL(18,1))),
           CASE WHEN MIN(v.available_bytes) / 1073741824.0 < @min_gb / 2 THEN N'La base crece en esta unidad: si se llena, Banbaj se detiene.' END
    FROM sys.database_files f CROSS APPLY sys.dm_os_volume_stats(DB_ID(), f.file_id) v
    GROUP BY v.volume_mount_point;

    /* Archivos de la base */
    INSERT INTO #r (AREA, REVISION, RESULTADO, VALOR, ACCION)
    SELECT N'Archivos', CONCAT(f.type_desc, N' ', f.name),
           CASE WHEN f.is_percent_growth = 1 OR (f.growth * 8 / 1024 < 64 AND f.growth > 0) OR f.growth = 0 THEN 'AVISO' ELSE 'OK' END,
           CONCAT(CAST(CAST(f.size AS BIGINT) * 8 / 1024.0 AS DECIMAL(18,0)), N' MB · usado ', CAST(FILEPROPERTY(f.name, 'SpaceUsed') * 8 / 1024.0 AS DECIMAL(18,0)), N' MB · crece ',
                  CASE WHEN f.is_percent_growth = 1 THEN CONCAT(f.growth, N'%') WHEN f.growth = 0 THEN N'no crece' ELSE CONCAT(f.growth * 8 / 1024, N' MB') END,
                  CASE WHEN f.max_size > 0 THEN CONCAT(N' · máximo ', CAST(CAST(f.max_size AS BIGINT) * 8 / 1024.0 AS DECIMAL(18,0)), N' MB') ELSE N'' END, N' · ', f.physical_name),
           CASE WHEN f.is_percent_growth = 1 THEN N'Crecer en % hace crecimientos cada vez más grandes y lentos: cambiar a MB fijos (sql/instalacion/12_administracion_bd.sql).'
                WHEN f.growth = 0 THEN N'El archivo no puede crecer: cuando se llene la base se detiene.'
                WHEN f.growth * 8 / 1024 < 64 THEN N'Crecimientos muy chicos fragmentan el archivo: usar 512 MB (datos) o 256 MB (log).' END
    FROM sys.database_files f;

    /* Log */
    SELECT @log_pct = CAST(used_log_space_in_percent AS DECIMAL(9,1)) FROM sys.dm_db_log_space_usage;
    SELECT @vlf = COUNT(*) FROM sys.dm_db_log_info(DB_ID());
    INSERT INTO #r (AREA, REVISION, RESULTADO, VALOR, ACCION) VALUES
      (N'Log', N'Uso del log y qué espera para reusarse', CASE WHEN @log_pct > 80 THEN 'AVISO' ELSE 'OK' END, CONCAT(@log_pct, N'% usado · espera: ', @espera),
       CASE WHEN @espera = 'LOG_BACKUP' AND @log_pct > 50 THEN N'Falta respaldo del log.' WHEN @log_pct > 80 THEN N'Revisar transacciones abiertas o el respaldo del log.' END),
      (N'Log', N'Archivos virtuales del log (VLF)', CASE WHEN @vlf > 1000 THEN 'AVISO' ELSE 'OK' END, CAST(@vlf AS NVARCHAR(12)),
       CASE WHEN @vlf > 1000 THEN N'Demasiados VLF hacen lento el arranque y la restauración: reducir el log y volver a crecerlo en pasos grandes (ver 12_administracion_bd.sql).' END);

    /* Tablas más grandes */
    INSERT INTO #r (AREA, REVISION, RESULTADO, VALOR, ACCION)
    SELECT TOP (8) N'Tablas', CONCAT(SCHEMA_NAME(t.schema_id), N'.', t.name), 'INFO',
           CONCAT(FORMAT(SUM(CASE WHEN p.index_id IN (0, 1) THEN p.row_count ELSE 0 END), 'N0'), N' renglones · ',
                  CAST(SUM(p.reserved_page_count) * 8 / 1024.0 AS DECIMAL(18,0)), N' MB',
                  CASE WHEN MAX(CAST(pa.data_compression AS INT)) > 0 THEN N' · comprimida' ELSE N'' END), NULL
    FROM sys.dm_db_partition_stats p
    JOIN sys.tables t ON t.object_id = p.object_id
    LEFT JOIN sys.partitions pa ON pa.partition_id = p.partition_id
    GROUP BY t.schema_id, t.name ORDER BY SUM(p.reserved_page_count) DESC;

    /* Índices fragmentados y estadísticas */
    INSERT INTO #r (AREA, REVISION, RESULTADO, VALOR, ACCION)
    SELECT N'Índices', N'Índices con más de 30% de fragmentación (más de 1,000 páginas)', CASE WHEN COUNT(*) > 0 THEN 'AVISO' ELSE 'OK' END,
           CAST(COUNT(*) AS NVARCHAR(12)), CASE WHEN COUNT(*) > 0 THEN N'Los arregla el mantenimiento del domingo (ops.sp_mantener_indices).' END
    FROM sys.dm_db_index_physical_stats(DB_ID(), NULL, NULL, NULL, 'LIMITED') s
    WHERE s.index_id > 0 AND s.page_count > 1000 AND s.avg_fragmentation_in_percent > 30;

    /* Opciones de la base */
    INSERT INTO #r (AREA, REVISION, RESULTADO, VALOR, ACCION)
    SELECT N'Opciones', N'Verificación de páginas, cierre y reducción automáticos',
           CASE WHEN page_verify_option_desc = 'CHECKSUM' AND is_auto_close_on = 0 AND is_auto_shrink_on = 0 THEN 'OK' ELSE 'AVISO' END,
           CONCAT(N'PAGE_VERIFY ', page_verify_option_desc, N' · AUTO_CLOSE ', IIF(is_auto_close_on = 1, N'ON', N'OFF'), N' · AUTO_SHRINK ', IIF(is_auto_shrink_on = 1, N'ON', N'OFF')),
           CASE WHEN page_verify_option_desc <> 'CHECKSUM' OR is_auto_close_on = 1 OR is_auto_shrink_on = 1 THEN N'Dejar PAGE_VERIFY CHECKSUM, AUTO_CLOSE OFF y AUTO_SHRINK OFF (12_administracion_bd.sql).' END
    FROM sys.databases WHERE database_id = DB_ID();

    /* Integridad: el DBCC CHECKDB corre sobre la copia restaurada (mantenimiento semanal) */
    INSERT INTO #r (AREA, REVISION, RESULTADO, VALOR, ACCION)
    SELECT N'Integridad', N'DBCC CHECKDB (sobre la copia restaurada)',
           CASE WHEN MAX(FECHA) >= DATEADD(DAY, -8, GETDATE()) THEN 'OK' ELSE 'AVISO' END,
           ISNULL(CONVERT(CHAR(16), MAX(FECHA), 120), N'nunca'), CASE WHEN MAX(FECHA) IS NULL OR MAX(FECHA) < DATEADD(DAY, -8, GETDATE()) THEN N'Revisar el job "Banbaj 486 mantenimiento".' END
    FROM ops.MANTENIMIENTO WHERE REVISION = N'Restaurar el respaldo de la base' AND RESULTADO = 'OK';

    /* Agente y jobs */
    BEGIN TRY
        INSERT INTO #r (AREA, REVISION, RESULTADO, VALOR, ACCION)
        SELECT N'Agente', servicename, CASE WHEN status_desc = 'Running' THEN 'OK' ELSE 'FALLA' END, CONCAT(status_desc, N' · inicio ', startup_type_desc),
               CASE WHEN status_desc <> 'Running' THEN N'Sin el Agente no corre ningún job: iniciarlo y dejarlo en Automático.' END
        FROM sys.dm_server_services WHERE servicename LIKE N'SQL Server Agent%';
    END TRY
    BEGIN CATCH
    END CATCH;
    INSERT INTO #r (AREA, REVISION, RESULTADO, VALOR, ACCION)
    SELECT N'Jobs', j.NOMBRE,
           CASE WHEN sj.job_id IS NULL THEN 'FALLA' WHEN sj.enabled = 0 THEN 'AVISO' WHEN h.run_status = 0 THEN 'AVISO' ELSE 'OK' END,
           CASE WHEN sj.job_id IS NULL THEN N'no existe'
                ELSE CONCAT(IIF(sj.enabled = 1, N'encendido', N'APAGADO'), N' · última vez ',
                            ISNULL(CONCAT(IIF(h.run_status = 1, N'OK', N'con error'), N' ', msdb.dbo.agent_datetime(h.run_date, h.run_time)), N'nunca')) END,
           CASE WHEN sj.job_id IS NULL THEN N'Correr sql/instalacion/02_crear_job_486.sql.' END
    FROM (VALUES (N'Banbaj 486 diario'), (N'Banbaj 486 respaldo'), (N'Banbaj 486 respaldo log'), (N'Banbaj 486 mantenimiento'), (N'Banbaj 486 administrador BD'), (N'Banbaj 486 ladas')) j(NOMBRE)
    LEFT JOIN msdb.dbo.sysjobs sj ON sj.name = j.NOMBRE
    OUTER APPLY (SELECT TOP (1) run_status, run_date, run_time FROM msdb.dbo.sysjobhistory WHERE job_id = sj.job_id AND step_id = 0 ORDER BY instance_id DESC) h;

    IF @guardar = 1
        INSERT INTO ops.MANTENIMIENTO (REVISION, RESULTADO, DETALLE)
        SELECT LEFT(CONCAT(N'DBA ', AREA, N': ', REVISION), 100), RESULTADO, LEFT(CONCAT(VALOR, CASE WHEN ACCION IS NOT NULL THEN N' · ' + ACCION END), 1000)
        FROM #r WHERE RESULTADO IN ('FALLA', 'AVISO');
    SELECT AREA, REVISION, RESULTADO, VALOR, ACCION FROM #r ORDER BY O;
END;
GO

/* ---------- Mantenimiento de índices y estadísticas (semanal) ---------- */
/* Índices de más de 1,000 páginas: 10-30% de fragmentación se reorganizan, más de 30% se reconstruyen (en línea si la edición
   lo permite). Después se actualizan las estadísticas. Con modelo FULL esto genera log: el respaldo de log de la hora lo toma. */
CREATE OR ALTER PROCEDURE ops.sp_mantener_indices
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @sql NVARCHAR(MAX), @t NVARCHAR(300), @i SYSNAME, @f DECIMAL(9,1), @n_reorg INT = 0, @n_rebuild INT = 0, @err INT = 0,
            @online NVARCHAR(30) = CASE WHEN CAST(SERVERPROPERTY('EngineEdition') AS INT) = 3 THEN N' WITH (ONLINE = ON)' ELSE N'' END, @det NVARCHAR(1000);
    DECLARE c CURSOR LOCAL FAST_FORWARD FOR
        SELECT QUOTENAME(SCHEMA_NAME(o.schema_id)) + N'.' + QUOTENAME(o.name), QUOTENAME(x.name), s.avg_fragmentation_in_percent
        FROM sys.dm_db_index_physical_stats(DB_ID(), NULL, NULL, NULL, 'LIMITED') s
        JOIN sys.objects o ON o.object_id = s.object_id AND o.type = 'U'
        JOIN sys.indexes x ON x.object_id = s.object_id AND x.index_id = s.index_id
        WHERE s.index_id > 0 AND s.page_count > 1000 AND s.avg_fragmentation_in_percent >= 10 AND x.name IS NOT NULL
          AND SCHEMA_NAME(o.schema_id) <> N'stg';                     -- las tablas de paso se recrean
    OPEN c; FETCH NEXT FROM c INTO @t, @i, @f;
    WHILE @@FETCH_STATUS = 0
    BEGIN
        SET @sql = N'ALTER INDEX ' + @i + N' ON ' + @t + CASE WHEN @f > 30 THEN N' REBUILD' + @online ELSE N' REORGANIZE' END + N';';
        BEGIN TRY
            EXEC (@sql);
            IF @f > 30 SET @n_rebuild += 1 ELSE SET @n_reorg += 1;
        END TRY
        BEGIN CATCH
            SET @err += 1;
        END CATCH;
        FETCH NEXT FROM c INTO @t, @i, @f;
    END;
    CLOSE c; DEALLOCATE c;
    EXEC sp_updatestats;
    SET @det = CONCAT(@n_rebuild, N' reconstruidos, ', @n_reorg, N' reorganizados', CASE WHEN @err > 0 THEN CONCAT(N', ', @err, N' con error') ELSE N'' END, N'; estadísticas actualizadas');
    INSERT INTO ops.MANTENIMIENTO (REVISION, RESULTADO, DETALLE) VALUES (N'Índices y estadísticas', CASE WHEN @err = 0 THEN 'OK' ELSE 'AVISO' END, @det);
END;
GO

/* ---------- Vigilancia del Agente y de los jobs ---------- */
/* La llama el Programador de tareas de Windows cada 30 minutos (tools/vigilar_job_486.cmd) y también el paso 5 del job.
   Avisa (hallazgo, una vez por hora y problema) si:
     - el Agente de SQL Server no está corriendo;
     - de lunes a viernes entre 07:45 y 22:00 el job diario está encendido y no ha corrido en 75 minutos;
     - el respaldo completo tiene más de 26 horas, o el del log más de RESPALDO_LOG_MAX_HORAS (con modelo FULL).
   Un job apagado a propósito se informa una vez al día. */
CREATE OR ALTER PROCEDURE ops.sp_vigilar_job
    @resultado NVARCHAR(1000) = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @c INT = ISNULL((SELECT MAX(ID_CORRIDA) FROM ops.CORRIDA WHERE CLIENTE = '486'), 0), @ahora DATETIME = GETDATE(), @hora TIME(0) = CAST(GETDATE() AS TIME(0)),
            @agente NVARCHAR(60), @ult DATETIME, @activo TINYINT, @p NVARCHAR(400), @clave NVARCHAR(400), @k NVARCHAR(30),
            @log_h INT = ISNULL(TRY_CONVERT(INT, cfg.fn_param('486', 'RESPALDO_LOG_MAX_HORAS')), 3);
    CREATE TABLE #p (PROBLEMA NVARCHAR(400), CADA VARCHAR(5));
    IF ISNULL(cfg.fn_param('486', 'VIGILAR_JOB'), '1') <> '1'
    BEGIN
        SET @resultado = N'VIGILANCIA APAGADA';
        RETURN;
    END;
    BEGIN TRY
        SELECT @agente = status_desc FROM sys.dm_server_services WHERE servicename LIKE N'SQL Server Agent%';
    END TRY
    BEGIN CATCH
    END CATCH;
    IF @agente IS NOT NULL AND @agente <> 'Running'
        INSERT INTO #p VALUES (CONCAT(N'El Agente de SQL Server está ', @agente, N': ningún job corre (diario, respaldos, mantenimiento). Iniciarlo en el servidor y dejarlo en Automático.'), 'HORA');
    SELECT @activo = enabled FROM msdb.dbo.sysjobs WHERE name = N'Banbaj 486 diario';
    SELECT @ult = MAX(msdb.dbo.agent_datetime(h.run_date, h.run_time))
    FROM msdb.dbo.sysjobhistory h JOIN msdb.dbo.sysjobs j ON j.job_id = h.job_id WHERE j.name = N'Banbaj 486 diario';
    IF @activo = 0
        INSERT INTO #p VALUES (N'El job "Banbaj 486 diario" está apagado: la actualización y la asignación no corren solas.', 'DIA');
    ELSE IF @activo = 1 AND cfg.fn_es_fin_de_semana(CAST(@ahora AS DATE)) = 0
         AND @hora BETWEEN '07:45' AND '22:00' AND (@ult IS NULL OR @ult < DATEADD(MINUTE, -75, @ahora))
        INSERT INTO #p VALUES (CONCAT(N'El job "Banbaj 486 diario" no corre desde ', ISNULL(CONVERT(CHAR(16), @ult, 120), N'nunca'), N' (debe correr cada 30 minutos).'), 'HORA');
    SELECT @ult = MAX(backup_finish_date) FROM msdb.dbo.backupset WHERE database_name = DB_NAME() AND type = 'D';
    IF @ult IS NULL OR @ult < DATEADD(HOUR, -26, @ahora)
        INSERT INTO #p VALUES (CONCAT(N'Sin respaldo completo de la base desde ', ISNULL(CONVERT(CHAR(16), @ult, 120), N'nunca'), N'. Revisar el job "Banbaj 486 respaldo".'), 'DIA');
    IF (SELECT recovery_model_desc FROM sys.databases WHERE database_id = DB_ID()) = 'FULL' AND ISNULL(cfg.fn_param('486', 'RESPALDO_LOG'), '1') = '1'
    BEGIN
        SELECT @ult = MAX(backup_finish_date) FROM msdb.dbo.backupset WHERE database_name = DB_NAME() AND type = 'L';
        IF @ult IS NULL OR @ult < DATEADD(HOUR, -@log_h, @ahora)
            INSERT INTO #p VALUES (CONCAT(N'Sin respaldo del log desde ', ISNULL(CONVERT(CHAR(16), @ult, 120), N'nunca'), N': el log de la base crece hasta llenar el disco. Revisar el job "Banbaj 486 respaldo log".'), 'HORA');
    END;
    IF NOT EXISTS (SELECT 1 FROM #p)
    BEGIN
        SET @resultado = N'TODO CORRE';
        RETURN;
    END;
    SET @resultado = LEFT((SELECT STRING_AGG(CAST(PROBLEMA AS NVARCHAR(MAX)), N' · ') FROM #p), 1000);
    IF @c = 0 RETURN;
    DECLARE v CURSOR LOCAL FAST_FORWARD FOR SELECT PROBLEMA, CADA FROM #p;
    OPEN v; FETCH NEXT FROM v INTO @p, @k;
    WHILE @@FETCH_STATUS = 0
    BEGIN
        /* Una vez por hora (o por día) cada problema: la marca va en la bitácora */
        SET @clave = LEFT(CONCAT(N'VIGILANCIA ', CASE @k WHEN 'DIA' THEN CONVERT(CHAR(10), @ahora, 120) ELSE CONVERT(CHAR(13), @ahora, 120) END, N': ', @p), 400);
        IF NOT EXISTS (SELECT 1 FROM ops.BITACORA WHERE ID_CORRIDA = @c AND PASO = 'VIGILANCIA' AND MENSAJE = @clave)
        BEGIN
            EXEC ops.sp_log @c, 'VIGILANCIA', 'AVISO', NULL, @clave;
            BEGIN TRY
                SET @p = CONCAT(N'[', CONVERT(CHAR(16), @ahora, 120), N'] ', @p);
                EXEC mail.sp_hallazgo @c, N'Vigilancia de Banbaj', @p, N'Estado completo: EXEC ops.sp_revision_dba;';
            END TRY
            BEGIN CATCH
            END CATCH;
        END;
        FETCH NEXT FROM v INTO @p, @k;
    END;
    CLOSE v; DEALLOCATE v;
END;
GO

/* ---------- Job "Banbaj 486 administrador BD" ---------- */
/* Todos los días a las 05:00: revisión de la base como administrador (ops.sp_revision_dba). Lo que quede en FALLA manda
   un hallazgo con la tabla de revisiones; lo que no esté OK queda en ops.MANTENIMIENTO. El día ADMIN_BD_DIA_INDICES
   (de fábrica 1 = domingo) además arregla índices y estadísticas (ops.sp_mantener_indices).
   @indices: NULL = según el día, 1 = sí, 0 = no. */
CREATE OR ALTER PROCEDURE ops.sp_administracion_bd
    @indices   BIT = NULL,
    @resultado NVARCHAR(400) = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @c INT = ISNULL((SELECT MAX(ID_CORRIDA) FROM ops.CORRIDA WHERE CLIENTE = '486'), 0), @f INT, @a INT, @msg NVARCHAR(4000), @tabla NVARCHAR(MAX),
            @dia INT = ISNULL(TRY_CONVERT(INT, cfg.fn_param('486', 'ADMIN_BD_DIA_INDICES')), 1);
    DECLARE @rev TABLE (O INT IDENTITY(1,1), AREA NVARCHAR(30), REVISION NVARCHAR(120), RESULTADO VARCHAR(6), VALOR NVARCHAR(1000), ACCION NVARCHAR(1000));
    /* Domingo = 1 sin importar @@DATEFIRST */
    IF @indices IS NULL SET @indices = CASE WHEN (DATEPART(WEEKDAY, GETDATE()) + @@DATEFIRST - 1) % 7 + 1 = @dia THEN 1 ELSE 0 END;
    IF @indices = 1
        BEGIN TRY
            EXEC ops.sp_mantener_indices;
        END TRY
        BEGIN CATCH
            SET @msg = LEFT(N'Índices: ' + ERROR_MESSAGE(), 1000);
            INSERT INTO ops.MANTENIMIENTO (REVISION, RESULTADO, DETALLE) VALUES (N'Índices y estadísticas', 'FALLA', @msg);
        END CATCH;
    INSERT INTO @rev (AREA, REVISION, RESULTADO, VALOR, ACCION) EXEC ops.sp_revision_dba @guardar = 1;
    SELECT @f = SUM(CASE WHEN RESULTADO = 'FALLA' THEN 1 ELSE 0 END), @a = SUM(CASE WHEN RESULTADO = 'AVISO' THEN 1 ELSE 0 END) FROM @rev;
    SET @resultado = CONCAT(N'ADMINISTRADOR BD: ', ISNULL(@f, 0), N' en FALLA · ', ISNULL(@a, 0), N' con AVISO', CASE WHEN @indices = 1 THEN N' · índices revisados' ELSE N'' END);
    IF @c > 0
    BEGIN
        DECLARE @est VARCHAR(10) = CASE WHEN @f > 0 THEN 'AVISO' ELSE 'OK' END;
        EXEC ops.sp_log @c, 'ADMINISTRADOR BD', @est, @f, @resultado;
    END;
    IF @f > 0 AND @c > 0
    BEGIN
        SET @tabla = (SELECT AREA AS [Área], REVISION AS [Revisión], RESULTADO AS [Resultado], ISNULL(VALOR, N'') AS [Valor], ISNULL(ACCION, N'') AS [Qué hacer]
                      FROM @rev WHERE RESULTADO IN ('FALLA', 'AVISO') ORDER BY CASE RESULTADO WHEN 'FALLA' THEN 0 ELSE 1 END, O FOR JSON PATH);
        SET @msg = CONCAT(@resultado, N' (', CONVERT(CHAR(10), GETDATE(), 103), N')');
        BEGIN TRY
            EXEC mail.sp_hallazgo @c, N'Administrador de la base con fallas', @msg, N'Estado completo: EXEC ops.sp_revision_dba;', @tabla;
        END TRY
        BEGIN CATCH
        END CATCH;
    END;
END;
GO
