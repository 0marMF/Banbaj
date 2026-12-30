USE [BNABAJ_486];
GO
/* =====================================================================
   Banbaj · Diagnóstico del entorno (se puede correr cuando quieras)
   ---------------------------------------------------------------------
   1. El resumen: una tabla con OK / AVISO / FALLA y qué hacer en cada caso.
   2. Consultas de detalle por tema, para cuando algo sale en AVISO o FALLA.
   Nada de esto toca el DAT, escribe en CYBER ni manda correos. El paso 1, con
   @escribir = 1, escribe y borra un archivo de prueba en las carpetas de salida
   y arma y borra un ZIP de prueba.
   Selecciona y ejecuta solo el bloque que necesites.
   ===================================================================== */

/* ---------- 1. Resumen ---------- */
/* Para pedir ayuda: copia el resultado PARA_COPIAR (el último) o la pestaña Mensajes; trae cada falla con su error completo */
EXEC ops.sp_diagnostico;                       -- todo, con prueba real de escritura y ZIP
-- EXEC ops.sp_diagnostico @escribir = 0;      -- sin escribir en disco
-- EXEC ops.sp_diagnostico @cyber = 0;         -- sin consultar CYBER


/* ---------- 2. Servidor y opciones ---------- */
SELECT servicename, status_desc, startup_type_desc, service_account FROM sys.dm_server_services;
SELECT name, value_in_use FROM sys.configurations
WHERE name IN ('Ole Automation Procedures', 'xp_cmdshell', 'Database Mail XPs', 'show advanced options');


/* ---------- 3. Conexiones ---------- */
SELECT name, product, provider, data_source, is_rpc_out_enabled, is_data_access_enabled, modify_date FROM sys.servers WHERE is_linked = 1;
SELECT s.name AS SERVIDOR, l.uses_self_credential, l.remote_name FROM sys.linked_logins l JOIN sys.servers s ON s.server_id = l.server_id WHERE s.is_linked = 1;
SELECT SISTEMA, USUARIO, CLAVE, FE_ACT FROM cfg.CAPTURA_CREDENCIAL;                  -- la clave sale como ********
SELECT CLAVE, VALOR FROM cfg.PARAMETRO WHERE CLIENTE = '486'
  AND CLAVE IN ('CYBER_LINKED_SERVER', 'CYBER_ORACLE_ORIGEN', 'CYBER_ORACLE_PROVEEDOR', 'TELBAJ_LINKED_SERVER', 'TELBAJ_ORIGEN', 'TELBAJ_PROVEEDOR', 'PNM_TABLA', 'TELBAJ_TABLAS');
-- Probar a mano (cada línea por separado):
-- EXEC ('select count(*) from RCVRY.delqmst where dmcompany = ''486'' and dmstatus is null') AT [CYBER];
-- SELECT * FROM OPENQUERY([192.168.50.51], 'select count(*) as rangos from CYBER.dbo.CAT_PNM');   -- la tabla de PNM_TABLA
-- SELECT TOP 5 * FROM OPENQUERY([192.168.50.51], 'select top 5 * from CYBER.dbo.CAT_PNM');          -- ver sus columnas
-- EXEC ops.sp_telefonos_refrescar_cyber;          -- vuelve a leer quejas y plan de numeración (mensajes en pantalla)


/* ---------- 4. Archivos que se generaron ---------- */
-- Rutas que usa la exportación
SELECT CLAVE, VALOR FROM cfg.PARAMETRO WHERE CLIENTE = '486' AND CLAVE IN ('RUTA_SALIDA', 'RUTA_7ZIP', 'EXPORTAR_AUTOMATICO');
-- Lo que escribió (o intentó escribir) cada corrida reciente
SELECT TOP (60) b.ID_CORRIDA, c.PROCESO, b.PASO, b.ESTATUS, b.REGISTROS, LEFT(b.MENSAJE, 300) AS MENSAJE, b.FECHA
FROM ops.BITACORA b JOIN ops.CORRIDA c ON c.ID_CORRIDA = b.ID_CORRIDA
WHERE b.PASO IN ('SALIDA', 'EXPORTAR', 'EXPORTAR AUTOMATICO', 'ZIP', 'ARCHIVOS') OR b.PASO LIKE 'EXPORTAR%'
ORDER BY b.ID DESC;
-- Plan de archivos de una corrida sin escribir nada (carpeta, nombre, líneas y el comando del ZIP)
-- EXEC ops.sp_exportar_salidas @id_corrida = <corrida>, @solo_mostrar = 1;
-- Volver a escribir los archivos de una corrida
-- EXEC ops.sp_exportar_auto <corrida>;
-- ¿Existe un archivo o carpeta? (lo ve la cuenta del servicio de SQL Server, no tu usuario)
-- EXEC master.dbo.xp_fileexist N'C:\Confidencial\BANBAJ\486\SALIDAS\';
-- Contenido de una carpeta (nivel 1, con archivos)
-- EXEC master.dbo.xp_dirtree N'C:\Confidencial\BANBAJ\486\SALIDAS\', 1, 1;


/* ---------- 5. Archivos de entrada de hoy ---------- */
EXEC ops.sp_prueba_archivos;                    -- si ya corriste sql/instalacion/06_limpiar_pruebas.sql, ya no existe; usa la consulta de abajo
SELECT CODIGO, PROCESO, SEGMENTO2, cfg.fn_ruta(RUTA, CAST(GETDATE() AS DATE)) AS CARPETA_HOY, PATRON_NOMBRE FROM cfg.ARCHIVO WHERE CLIENTE = '486' AND ACTIVO = 1 ORDER BY PROCESO, ORDEN;


/* ---------- 6. Correo ---------- */
SELECT DISTINCT PERFIL_DBMAIL FROM mail.PLANTILLA;
SELECT p.name AS PERFIL, a.name AS CUENTA, a.email_address, s.servername, s.port, s.enable_ssl
FROM msdb.dbo.sysmail_profile p
JOIN msdb.dbo.sysmail_profileaccount pa ON pa.profile_id = p.profile_id
JOIN msdb.dbo.sysmail_account a ON a.account_id = pa.account_id
JOIN msdb.dbo.sysmail_server s ON s.account_id = a.account_id;
SELECT TOP (20) PLANTILLA, ESTATUS, LEFT(ERROR, 300) AS ERROR, FECHA FROM mail.ENVIO ORDER BY ID DESC;
SELECT TOP (20) log_date, event_type, LEFT(description, 400) AS DESCRIPCION FROM msdb.dbo.sysmail_event_log ORDER BY log_date DESC;
SELECT TOP (20) mailitem_id, recipients, subject, sent_status, send_request_date, sent_date FROM msdb.dbo.sysmail_allitems ORDER BY mailitem_id DESC;
SELECT LISTA, EMAIL, TIPO, ACTIVO, VIGENTE_DESDE, VIGENTE_HASTA FROM mail.DESTINATARIO ORDER BY LISTA, TIPO, EMAIL;
-- Si los correos se quedan en la cola: EXEC msdb.dbo.sysmail_start_sp;


/* ---------- 7. Jobs ---------- */
SELECT j.name, j.enabled, sc.name AS PROGRAMACION, sc.enabled AS PROG_HABILITADA,
       msdb.dbo.agent_datetime(NULLIF(js.next_run_date, 0), js.next_run_time) AS SIGUIENTE
FROM msdb.dbo.sysjobs j
LEFT JOIN msdb.dbo.sysjobschedules js ON js.job_id = j.job_id
LEFT JOIN msdb.dbo.sysschedules sc ON sc.schedule_id = js.schedule_id
WHERE j.name LIKE N'Banbaj%';
SELECT TOP (30) j.name, h.step_id, h.step_name, CASE h.run_status WHEN 1 THEN 'OK' WHEN 0 THEN 'ERROR' WHEN 3 THEN 'CANCELADO' ELSE CAST(h.run_status AS VARCHAR) END AS ESTATUS,
       msdb.dbo.agent_datetime(h.run_date, h.run_time) AS CUANDO, LEFT(h.message, 400) AS MENSAJE
FROM msdb.dbo.sysjobhistory h JOIN msdb.dbo.sysjobs j ON j.job_id = h.job_id
WHERE j.name LIKE N'Banbaj%' ORDER BY h.instance_id DESC;


/* ---------- 8. Corridas y bitácora ---------- */
SELECT TOP (20) ID_CORRIDA, PROCESO, FECHA_PROCESO, ESTATUS, REVERTIDA_AUTO, INICIO, FIN, LEFT(MENSAJE, 300) AS MENSAJE FROM ops.CORRIDA ORDER BY ID_CORRIDA DESC;
SELECT TOP (40) ID_CORRIDA, PASO, ESTATUS, REGISTROS, LEFT(MENSAJE, 400) AS MENSAJE, FECHA FROM ops.BITACORA WHERE ESTATUS IN ('ERROR', 'AVISO') ORDER BY ID DESC;
-- Todo lo de una corrida:
-- SELECT PASO, ESTATUS, REGISTROS, MENSAJE, FECHA FROM ops.BITACORA WHERE ID_CORRIDA = <corrida> ORDER BY ID;
-- Scripts de CYBER que armó una corrida (y si ya se ejecutaron, en la bitácora 'ACT CYBER …' / 'ARRIBO …'):
-- SELECT SCRIPT, COUNT(*) AS SENTENCIAS FROM ops.CYBER_SCRIPT WHERE ID_CORRIDA = <corrida> GROUP BY SCRIPT;


/* ---------- 9. Teléfonos (configuración que cambia el resultado) ---------- */
SELECT COUNT(*) AS RANGOS, SUM(IIF(TIPORED = 'MOVIL', 1, 0)) AS MOVILES FROM cfg.PLAN_NUMERACION;
SELECT COUNT(*) AS LADAS_VALIDAS, MAX(FE_CARGA) AS ULTIMA_CARGA FROM cfg.PHNVAL;
SELECT TOP (5) FE_INICIO, ESTATUS, FILAS, ALTAS, BAJAS, LEFT(MENSAJE, 300) AS MENSAJE FROM cfg.PHNVAL_CARGA ORDER BY ID DESC;
SELECT COUNT(*) AS QUEJAS_CYBER FROM cfg.TEL_QUEJA_CYBER;
SELECT CLAVE, VALOR FROM cfg.PARAMETRO WHERE CLIENTE = '486' AND (CLAVE LIKE 'TEL[_]%' OR CLAVE LIKE 'TELBAJ%' OR CLAVE = 'PNM_TABLA') ORDER BY CLAVE;


/* ---------- 10. Parámetros que conviene revisar antes de cada etapa ---------- */
SELECT CLAVE, VALOR FROM cfg.PARAMETRO WHERE CLIENTE = '486'
  AND (CLAVE LIKE '%AUTOMATIC%' OR CLAVE IN ('CORREO_PRUEBA_PARA', 'CYBER_SOLO_LECTURA', 'CYBER_PROC_CORREOS', 'CYBER_PROC_TELEFONOS', 'CYBER_PROC_TEL_DEPURA',
                                             'TEL_DEPURACION', 'VALIDAR_LAYOUT', 'VALIDAR_DATOS', 'TOPE_DEVOLUCION_PCT', 'RETROCESO_AUTOMATICO'))
ORDER BY CLAVE;


/* ---------- 11. Fechas de la primera asignación del mes, por base maestra ---------- */
/* Cada base (TDC, CONSUMO, HIPOTECARIO) tiene su propio primero de mes: la primera
   asignación OK del mes que trae esa base pone FE_ASIG y FE_REC del día solo a sus cuentas. */
SELECT c.ID_CORRIDA, c.FECHA_PROCESO, a.SEGMENTO2, a.CODIGO
FROM ops.CORRIDA c
JOIN ops.ARCHIVO_CARGADO ac ON ac.ID_CORRIDA = c.ID_CORRIDA AND ac.ESTATUS = 'CARGADO'
JOIN cfg.ARCHIVO a ON a.ID_ARCHIVO = ac.ID_ARCHIVO AND a.PROCESO = 'ASIG' AND a.SEGMENTO2 IS NOT NULL
WHERE c.CLIENTE = '486' AND c.PROCESO = 'ASIG' AND c.ESTATUS = 'OK'
  AND c.FECHA_PROCESO >= DATEFROMPARTS(YEAR(GETDATE()), MONTH(GETDATE()), 1)
ORDER BY a.SEGMENTO2, c.FECHA_PROCESO, c.ID_CORRIDA;
SELECT SEGMENTO2, FE_REC, COUNT(*) AS CUENTAS FROM dat.DAT_486 WHERE CLIENTE = '486'
GROUP BY SEGMENTO2, FE_REC ORDER BY SEGMENTO2, FE_REC DESC;
SELECT ID_CORRIDA, FECHA, MENSAJE FROM ops.BITACORA WHERE PASO = 'ASIG FECHAS MES' ORDER BY ID DESC;
