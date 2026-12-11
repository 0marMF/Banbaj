/* =====================================================================
   Banbaj · Instalación 12 · Ajustes de administración de la base (una vez)
   ---------------------------------------------------------------------
   Antes: correr todos los scripts de sql/ y sql/instalacion/02_crear_job_486.sql
   (crea los jobs de respaldo completo, respaldo del log y mantenimiento).

   Córrelo primero como viene (@confirmar = 0): solo muestra cómo está y qué
   cambiaría. Después con @confirmar = 1. Cada bloque se puede apagar.

   A. Modelo de recuperación FULL: con SIMPLE solo se puede regresar al
      respaldo de la noche anterior; con FULL y el respaldo del log de cada
      hora se puede regresar a cualquier hora (ops.sp_comandos_restaurar).
      Al cambiarlo se saca un respaldo completo en ese momento (empieza la
      cadena de respaldos de log). IMPORTANTE: con FULL el job
      "Banbaj 486 respaldo log" debe estar encendido; si no, el log crece
      hasta llenar el disco (ops.sp_vigilar_job avisa).
   B. Crecimiento de los archivos en MB fijos (datos 512 MB, log 256 MB) en
      lugar de porcentaje o pasos muy chicos.
   C. Opciones: PAGE_VERIFY CHECKSUM, AUTO_CLOSE OFF, AUTO_SHRINK OFF.
   D. El Agente de SQL Server se reinicia solo si se detiene inesperadamente.
   E. Compresión de página en las tablas que más crecen (copias del DAT por
      corrida, líneas de salida, bitácora, rechazos, bases recibidas): la base
      y sus respaldos ocupan menos en D:. Reconstruye esas tablas: correr
      fuera del horario del job (después de las 22:00 o en fin de semana).
   ===================================================================== */
USE [BNABAJ_486];
GO
DECLARE @confirmar BIT = 0,
        @modelo_full BIT = 1,      -- A
        @crecimiento BIT = 1,      -- B
        @opciones BIT = 1,         -- C
        @agente BIT = 1,           -- D
        @comprimir BIT = 1;        -- E

DECLARE @sql NVARCHAR(MAX), @db SYSNAME = DB_NAME(), @r NVARCHAR(400);
CREATE TABLE #plan (O INT IDENTITY(1,1), BLOQUE CHAR(1), QUE NVARCHAR(300), AHORA NVARCHAR(300), CAMBIO NVARCHAR(MAX));

/* A */
IF @modelo_full = 1 AND (SELECT recovery_model_desc FROM sys.databases WHERE database_id = DB_ID()) <> 'FULL'
    INSERT INTO #plan (BLOQUE, QUE, AHORA, CAMBIO)
    SELECT 'A', N'Modelo de recuperación', recovery_model_desc, N'ALTER DATABASE ' + QUOTENAME(@db) + N' SET RECOVERY FULL;'
    FROM sys.databases WHERE database_id = DB_ID();
/* B */
IF @crecimiento = 1
    INSERT INTO #plan (BLOQUE, QUE, AHORA, CAMBIO)
    SELECT 'B', CONCAT(N'Crecimiento de ', name),
           CASE WHEN is_percent_growth = 1 THEN CONCAT(growth, N'%') ELSE CONCAT(growth * 8 / 1024, N' MB') END,
           CONCAT(N'ALTER DATABASE ', QUOTENAME(@db), N' MODIFY FILE (NAME = N''', name, N''', FILEGROWTH = ', CASE type WHEN 1 THEN N'256MB' ELSE N'512MB' END, N');')
    FROM sys.database_files
    WHERE is_percent_growth = 1 OR growth * 8 / 1024 < CASE type WHEN 1 THEN 256 ELSE 512 END;
/* C */
IF @opciones = 1
    INSERT INTO #plan (BLOQUE, QUE, AHORA, CAMBIO)
    SELECT 'C', v.QUE, v.AHORA, v.CAMBIO
    FROM sys.databases d
    CROSS APPLY (VALUES (N'PAGE_VERIFY', d.page_verify_option_desc, CASE WHEN d.page_verify_option_desc <> 'CHECKSUM' THEN N'ALTER DATABASE ' + QUOTENAME(@db) + N' SET PAGE_VERIFY CHECKSUM;' END),
                        (N'AUTO_CLOSE', IIF(d.is_auto_close_on = 1, N'ON', N'OFF'), CASE WHEN d.is_auto_close_on = 1 THEN N'ALTER DATABASE ' + QUOTENAME(@db) + N' SET AUTO_CLOSE OFF;' END),
                        (N'AUTO_SHRINK', IIF(d.is_auto_shrink_on = 1, N'ON', N'OFF'), CASE WHEN d.is_auto_shrink_on = 1 THEN N'ALTER DATABASE ' + QUOTENAME(@db) + N' SET AUTO_SHRINK OFF;' END)) v(QUE, AHORA, CAMBIO)
    WHERE d.database_id = DB_ID() AND v.CAMBIO IS NOT NULL;
/* D */
IF @agente = 1
    INSERT INTO #plan (BLOQUE, QUE, AHORA, CAMBIO)
    VALUES ('D', N'Reinicio automático del Agente de SQL Server', N'(revisar en el Agente)', N'EXEC msdb.dbo.sp_set_sqlagent_properties @monitor_autostart = 1;');
/* E */
IF @comprimir = 1
    INSERT INTO #plan (BLOQUE, QUE, AHORA, CAMBIO)
    SELECT 'E', CONCAT(N'Compresión de ', s.name, N'.', t.name, N' (', CAST(SUM(p.reserved_page_count) * 8 / 1024.0 AS DECIMAL(18,0)), N' MB)'),
           MAX(pa.data_compression_desc),
           CONCAT(N'ALTER TABLE ', QUOTENAME(s.name), N'.', QUOTENAME(t.name), N' REBUILD WITH (DATA_COMPRESSION = PAGE); ',
                  N'IF EXISTS (SELECT 1 FROM sys.indexes WHERE object_id = OBJECT_ID(N''', s.name, N'.', t.name, N''') AND type = 2) ',
                  N'ALTER INDEX ALL ON ', QUOTENAME(s.name), N'.', QUOTENAME(t.name), N' REBUILD WITH (DATA_COMPRESSION = PAGE);')
    FROM sys.tables t JOIN sys.schemas s ON s.schema_id = t.schema_id
    JOIN sys.dm_db_partition_stats p ON p.object_id = t.object_id
    JOIN sys.partitions pa ON pa.partition_id = p.partition_id
    WHERE s.name + N'.' + t.name IN (N'ops.RESPALDO_DAT_486', N'ops.SALIDA_LINEA', N'ops.BITACORA', N'ops.RECHAZO', N'dat.BASE_RECIBIDA',
                                     N'ops.CYBER_SCRIPT', N'dat.HISTORIA_FOLIO', N'ops.DAT_CAMBIO_DETALLE')
    GROUP BY s.name, t.name
    HAVING MAX(CAST(pa.data_compression AS INT)) < 2;

IF @confirmar = 0
BEGIN
    SELECT BLOQUE, QUE, AHORA, CAMBIO FROM #plan ORDER BY O;
    PRINT 'Vista previa: no se cambió nada. Cambia @confirmar = 1 para aplicar.';
    RETURN;
END;

DECLARE @b CHAR(1), @c NVARCHAR(MAX);
DECLARE p CURSOR LOCAL FAST_FORWARD FOR SELECT BLOQUE, CAMBIO FROM #plan ORDER BY O;
OPEN p; FETCH NEXT FROM p INTO @b, @c;
WHILE @@FETCH_STATUS = 0
BEGIN
    EXEC (@c);
    PRINT CONCAT(@b, ': ', @c);
    FETCH NEXT FROM p INTO @b, @c;
END;
CLOSE p; DEALLOCATE p;
/* Con FULL la cadena de log empieza con un respaldo completo */
IF EXISTS (SELECT 1 FROM #plan WHERE BLOQUE = 'A')
BEGIN
    EXEC ops.sp_respaldar_bd @resultado = @r OUTPUT;
    PRINT @r;
    EXEC ops.sp_respaldar_log @resultado = @r OUTPUT;
    PRINT @r;
END;
INSERT INTO ops.MANTENIMIENTO (REVISION, RESULTADO, DETALLE)
SELECT N'Ajuste de administración (12)', 'OK', LEFT(CONCAT(BLOQUE, N': ', QUE, N' (antes ', AHORA, N')'), 1000) FROM #plan;
SELECT BLOQUE, QUE, AHORA AS ANTES, N'APLICADO' AS RESULTADO FROM #plan ORDER BY O;
EXEC ops.sp_revision_dba;
GO
