/* =====================================================================
   Banbaj · Instalación 2 de 3 · Jobs de SQL Server Agent (una vez)
   ---------------------------------------------------------------------
   "Banbaj 486 diario": cada 30 minutos, de lunes a viernes, de 07:00 a 22:00,
   en la base indicada. Seis pasos. Si la actualización, la asignación o el
   arribo fallan (o los gescar no salen bien), el job se BLOQUEA: no sigue con
   los demás pasos (salvo el 5, revisar correos, y el 6, cierre) y en las vueltas siguientes
   tampoco, hasta que alguien revise y lo libere:
       EXEC ops.sp_job_estado;
       EXEC ops.sp_liberar_job @motivo = N'qué se revisó y corrigió';
   El cuadre de pagos solo avisa. En el historial del job se ve qué paso falló:
     1 Actualización   ops.sp_paso_actualizacion
     2 Cuadre de pagos ops.sp_paso_cuadre
     3 Asignación      ops.sp_paso_asignacion (bases nuevas, atrasadas o segunda del día)
     4 Arribo          ops.sp_paso_arribo
     5 Correos         ops.sp_paso_correos (avisa si hay correos sin enviar)
     6 Cierre          ops.sp_paso_cierre (desde CIERRE_DIARIO_HORA, correo de cierre del día
                       con la conciliación DAT contra CYBER; una vez al día)
   Ningún paso repite lo que ya quedó hecho. Se puede correr un solo paso con
   "Start Job at Step..." o llamando su procedimiento.
   Lo que corre el job queda en la bitácora con ORIGEN = JOB.
   Si el job ya existía, conserva si estaba encendido o apagado.
   Cambia @base si la base no se llama BNABAJ_486.
   ===================================================================== */
USE msdb;
GO
DECLARE @base SYSNAME = N'BNABAJ_486', @job SYSNAME = N'Banbaj 486 diario', @id UNIQUEIDENTIFIER, @encendido TINYINT = 1;

IF EXISTS (SELECT 1 FROM msdb.dbo.sysjobs WHERE name = @job)
BEGIN
    SELECT @encendido = enabled FROM msdb.dbo.sysjobs WHERE name = @job;
    EXEC msdb.dbo.sp_delete_job @job_name = @job;
END;

EXEC msdb.dbo.sp_add_job @job_name = @job, @enabled = @encendido,
     @description = N'Actualización, cuadre, asignación, arribo, revisión de correos y cierre del día del cliente 486 (un paso cada uno)', @job_id = @id OUTPUT;

/* Cada paso marca la sesión como JOB (bitácora). Si el job está bloqueado el paso no hace nada y sigue.
   Si el resultado trae error, el paso falla (se ve en el historial) y salta al paso 5. */
DECLARE @pre NVARCHAR(400) = N'EXEC sp_set_session_context N''BANBAJ_ORIGEN'', N''JOB''; '
      + N'IF cfg.fn_es_fin_de_semana(CAST(GETDATE() AS DATE)) = 1 RETURN; DECLARE @r NVARCHAR(2000); ';
DECLARE @post NVARCHAR(200) = N' IF @r LIKE N''BLOQUEADO%'' RETURN; IF @r LIKE N''%CON ERROR%'' THROW 50900, @r, 1;';
DECLARE @c1 NVARCHAR(MAX) = @pre + N'EXEC ops.sp_paso_actualizacion @resultado = @r OUTPUT;' + @post,
        @c2 NVARCHAR(MAX) = @pre + N'EXEC ops.sp_paso_cuadre @resultado = @r OUTPUT;' + @post,
        @c3 NVARCHAR(MAX) = @pre + N'EXEC ops.sp_paso_asignacion @resultado = @r OUTPUT;' + @post,
        @c4 NVARCHAR(MAX) = @pre + N'EXEC ops.sp_paso_arribo @resultado = @r OUTPUT;' + @post,
        @c5 NVARCHAR(MAX) = @pre + N'EXEC ops.sp_paso_correos @resultado = @r OUTPUT;',
        @c6 NVARCHAR(MAX) = @pre + N'EXEC ops.sp_paso_cierre @resultado = @r OUTPUT;' + @post;
EXEC msdb.dbo.sp_add_jobstep @job_id = @id, @step_id = 1, @step_name = N'1 Actualizacion', @subsystem = N'TSQL', @database_name = @base,
     @command = @c1, @on_success_action = 3, @on_fail_action = 4, @on_fail_step_id = 5;
EXEC msdb.dbo.sp_add_jobstep @job_id = @id, @step_id = 2, @step_name = N'2 Cuadre de pagos', @subsystem = N'TSQL', @database_name = @base,
     @command = @c2, @on_success_action = 3, @on_fail_action = 3;
EXEC msdb.dbo.sp_add_jobstep @job_id = @id, @step_id = 3, @step_name = N'3 Asignacion', @subsystem = N'TSQL', @database_name = @base,
     @command = @c3, @on_success_action = 3, @on_fail_action = 4, @on_fail_step_id = 5;
EXEC msdb.dbo.sp_add_jobstep @job_id = @id, @step_id = 4, @step_name = N'4 Arribo', @subsystem = N'TSQL', @database_name = @base,
     @command = @c4, @on_success_action = 3, @on_fail_action = 4, @on_fail_step_id = 5;
EXEC msdb.dbo.sp_add_jobstep @job_id = @id, @step_id = 5, @step_name = N'5 Correos', @subsystem = N'TSQL', @database_name = @base,
     @command = @c5, @on_success_action = 3, @on_fail_action = 3;
EXEC msdb.dbo.sp_add_jobstep @job_id = @id, @step_id = 6, @step_name = N'6 Cierre', @subsystem = N'TSQL', @database_name = @base,
     @command = @c6, @on_success_action = 1, @on_fail_action = 2;
EXEC msdb.dbo.sp_update_job @job_id = @id, @start_step_id = 1;
EXEC msdb.dbo.sp_add_jobschedule @job_id = @id, @name = N'Cada 30 min, L-V 07:00-22:00', @enabled = 1,
     @freq_type = 8, @freq_interval = 62, @freq_recurrence_factor = 1,     -- semanal; 62 = lunes a viernes
     @freq_subday_type = 4, @freq_subday_interval = 30,                     -- cada 30 minutos
     @active_start_time = 70000, @active_end_time = 220000;
EXEC msdb.dbo.sp_add_jobserver @job_id = @id, @server_name = N'(local)';
PRINT CONCAT(N'Job "', @job, N'" con 6 pasos (', CASE WHEN @encendido = 1 THEN N'encendido' ELSE N'apagado, como estaba' END, N').');
GO

/* "Banbaj 486 ladas": el día 1 de cada mes a las 06:00 copia de CYBER la tabla de ladas válidas
   (PHNVAL) a cfg.PHNVAL con ops.sp_phnval_actualizar. Si falla, el paso queda en error, llega
   HALLAZGO_486 y los teléfonos se siguen validando con la copia anterior. */
DECLARE @base SYSNAME = N'BNABAJ_486', @job SYSNAME = N'Banbaj 486 ladas', @id UNIQUEIDENTIFIER;

IF EXISTS (SELECT 1 FROM msdb.dbo.sysjobs WHERE name = @job)
    EXEC msdb.dbo.sp_delete_job @job_name = @job;

EXEC msdb.dbo.sp_add_job @job_name = @job, @enabled = 1,
     @description = N'Copia mensual de las ladas válidas de CYBER (PHNVAL) a cfg.PHNVAL (ops.sp_phnval_actualizar)', @job_id = @id OUTPUT;
EXEC msdb.dbo.sp_add_jobstep @job_id = @id, @step_name = N'sp_phnval_actualizar', @subsystem = N'TSQL',
     @database_name = @base, @command = N'EXEC ops.sp_phnval_actualizar;', @retry_attempts = 2, @retry_interval = 60;   -- dos reintentos, una hora entre cada uno
EXEC msdb.dbo.sp_add_jobschedule @job_id = @id, @name = N'Día 1 de cada mes, 06:00', @enabled = 1,
     @freq_type = 16, @freq_interval = 1, @freq_recurrence_factor = 1,     -- mensual, día 1
     @active_start_time = 60000;
EXEC msdb.dbo.sp_add_jobserver @job_id = @id, @server_name = N'(local)';
GO

/* "Banbaj 486 mantenimiento": los domingos a las 06:00 depura lo viejo (ops.sp_retencion: salidas y scripts de más de
   RETENCION_SALIDAS_DIAS, bitácora de más de RETENCION_BITACORA_DIAS, cuerpo de correos de más de RETENCION_CORREOS_DIAS)
   y prueba que el último respaldo del DAT se pueda restaurar y que el respaldo de la base se pueda restaurar
   (ops.sp_probar_restauracion). Si algo falla llega HALLAZGO_486. Historial: ops.MANTENIMIENTO. */
DECLARE @base SYSNAME = N'BNABAJ_486', @job SYSNAME = N'Banbaj 486 mantenimiento', @id UNIQUEIDENTIFIER;

IF EXISTS (SELECT 1 FROM msdb.dbo.sysjobs WHERE name = @job)
    EXEC msdb.dbo.sp_delete_job @job_name = @job;

EXEC msdb.dbo.sp_add_job @job_name = @job, @enabled = 1,
     @description = N'Retención de datos viejos y prueba de restauración del respaldo del DAT (ops.sp_mantenimiento)', @job_id = @id OUTPUT;
EXEC msdb.dbo.sp_add_jobstep @job_id = @id, @step_name = N'sp_mantenimiento', @subsystem = N'TSQL',
     @database_name = @base, @command = N'EXEC sp_set_session_context N''BANBAJ_ORIGEN'', N''JOB''; EXEC ops.sp_mantenimiento @confirmar = 1;';
EXEC msdb.dbo.sp_add_jobschedule @job_id = @id, @name = N'Domingos 06:00', @enabled = 1,
     @freq_type = 8, @freq_interval = 1, @freq_recurrence_factor = 1,      -- semanal; 1 = domingo
     @active_start_time = 60000;
EXEC msdb.dbo.sp_add_jobserver @job_id = @id, @server_name = N'(local)';
GO

/* "Banbaj 486 respaldo": todos los días a las 23:00 (después del job diario), respaldo completo de la base en
   RESPALDO_BD_RUTA (D:\Respaldos_BD_BNBJ\), verificado; se guardan RESPALDO_BD_DIAS_GUARDAR días (ops.sp_respaldar_bd).
   La prueba de que se puede restaurar la hace el job de mantenimiento cada domingo. */
DECLARE @base SYSNAME = N'BNABAJ_486', @job SYSNAME = N'Banbaj 486 respaldo', @id UNIQUEIDENTIFIER;

IF EXISTS (SELECT 1 FROM msdb.dbo.sysjobs WHERE name = @job)
    EXEC msdb.dbo.sp_delete_job @job_name = @job;

EXEC msdb.dbo.sp_add_job @job_name = @job, @enabled = 1,
     @description = N'Respaldo completo diario de la base en RESPALDO_BD_RUTA (ops.sp_respaldar_bd)', @job_id = @id OUTPUT;
EXEC msdb.dbo.sp_add_jobstep @job_id = @id, @step_name = N'sp_respaldar_bd', @subsystem = N'TSQL', @database_name = @base,
     @command = N'EXEC sp_set_session_context N''BANBAJ_ORIGEN'', N''JOB''; DECLARE @r NVARCHAR(400); EXEC ops.sp_respaldar_bd @resultado = @r OUTPUT; IF @r LIKE N''RESPALDO CON ERROR%'' THROW 50901, @r, 1;',
     @retry_attempts = 1, @retry_interval = 30;
EXEC msdb.dbo.sp_add_jobschedule @job_id = @id, @name = N'Diario 23:00', @enabled = 1,
     @freq_type = 4, @freq_interval = 1, @active_start_time = 230000;
EXEC msdb.dbo.sp_add_jobserver @job_id = @id, @server_name = N'(local)';
GO

/* "Banbaj 486 respaldo log": cada hora, respaldo del log en <RESPALDO_BD_RUTA>\LOG\ (ops.sp_respaldar_log). Solo hace algo
   con modelo de recuperación FULL (sql/instalacion/12_administracion_bd.sql); con SIMPLE responde y termina. */
DECLARE @base SYSNAME = N'BNABAJ_486', @job SYSNAME = N'Banbaj 486 respaldo log', @id UNIQUEIDENTIFIER;

IF EXISTS (SELECT 1 FROM msdb.dbo.sysjobs WHERE name = @job)
    EXEC msdb.dbo.sp_delete_job @job_name = @job;

EXEC msdb.dbo.sp_add_job @job_name = @job, @enabled = 1,
     @description = N'Respaldo del log cada hora en RESPALDO_BD_RUTA\LOG (ops.sp_respaldar_log)', @job_id = @id OUTPUT;
EXEC msdb.dbo.sp_add_jobstep @job_id = @id, @step_name = N'sp_respaldar_log', @subsystem = N'TSQL', @database_name = @base,
     @command = N'EXEC sp_set_session_context N''BANBAJ_ORIGEN'', N''JOB''; DECLARE @r NVARCHAR(400); EXEC ops.sp_respaldar_log @resultado = @r OUTPUT; IF @r LIKE N''RESPALDO DE LOG CON ERROR%'' THROW 50902, @r, 1;';
EXEC msdb.dbo.sp_add_jobschedule @job_id = @id, @name = N'Cada hora', @enabled = 1,
     @freq_type = 4, @freq_interval = 1, @freq_subday_type = 8, @freq_subday_interval = 1,
     @active_start_time = 1500, @active_end_time = 235959;               -- a los 15 minutos de cada hora
EXEC msdb.dbo.sp_add_jobserver @job_id = @id, @server_name = N'(local)';
GO

/* "Banbaj 486 administrador BD": todos los días a las 05:00 revisa la base como administrador (respaldos, espacio en D:,
   archivos y crecimiento, log, índices, opciones, Agente y jobs) y manda hallazgo si algo está en FALLA; los domingos
   además arregla índices y estadísticas (ops.sp_administracion_bd). */
DECLARE @base SYSNAME = N'BNABAJ_486', @job SYSNAME = N'Banbaj 486 administrador BD', @id UNIQUEIDENTIFIER;

IF EXISTS (SELECT 1 FROM msdb.dbo.sysjobs WHERE name = @job)
    EXEC msdb.dbo.sp_delete_job @job_name = @job;

EXEC msdb.dbo.sp_add_job @job_name = @job, @enabled = 1,
     @description = N'Revisión diaria de la base como administrador e índices los domingos (ops.sp_administracion_bd)', @job_id = @id OUTPUT;
EXEC msdb.dbo.sp_add_jobstep @job_id = @id, @step_name = N'sp_administracion_bd', @subsystem = N'TSQL', @database_name = @base,
     @command = N'EXEC sp_set_session_context N''BANBAJ_ORIGEN'', N''JOB''; EXEC ops.sp_administracion_bd;';
EXEC msdb.dbo.sp_add_jobschedule @job_id = @id, @name = N'Diario 05:00', @enabled = 1,
     @freq_type = 4, @freq_interval = 1, @active_start_time = 50000;
EXEC msdb.dbo.sp_add_jobserver @job_id = @id, @server_name = N'(local)';
GO
