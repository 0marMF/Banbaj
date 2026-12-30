USE [BNABAJ_486];   -- base del 486 (si la instalas con otro nombre, cámbialo aquí)
GO
/* =====================================================================
   Banbaj · Instalación 3 de 3 · Rutas, Oracle y credenciales (en la base BNABAJ_486)
   ---------------------------------------------------------------------
   Reemplaza cada <<…>> antes de correrlo; el script se detiene si queda alguno.
   Las contraseñas se guardan cifradas; borra este archivo editado al terminar
   (no lo subas al repositorio con las contraseñas escritas).
   ===================================================================== */
SET NOCOUNT ON;
DECLARE @oracle        NVARCHAR(400) = N'<<host:1521/servicio>>',          -- Oracle de CYBER
        @usuario_ora   NVARCHAR(128) = N'<<usuario Oracle>>',
        @clave_ora     NVARCHAR(256) = N'<<contraseña Oracle>>',
        @clave_zip     NVARCHAR(256) = N'<<contraseña ZIP, ej. *Bajio{MM}{AAAA}>>',
        /* SQL Server 192.168.50.53 (quejas de teléfonos). Vacíos = entra con la cuenta de Windows */
        @usuario_sql   NVARCHAR(128) = N'<<usuario SQL Server 50.53, o vacío>>',
        @clave_sql     NVARCHAR(256) = N'<<contraseña SQL Server 50.53, o vacío>>',
        /* SQL Server 192.168.50.51 (plan de numeración): su usuario y contraseña son distintos. Vacíos = usa los del 50.53 */
        @usuario_pnm   NVARCHAR(128) = N'<<usuario SQL Server 50.51, o vacío>>',
        @clave_pnm     NVARCHAR(256) = N'<<contraseña SQL Server 50.51, o vacío>>';

IF CONCAT(@oracle, @usuario_ora, @clave_ora, @clave_zip, @usuario_sql, @clave_sql, @usuario_pnm, @clave_pnm) LIKE N'%<<%'
    THROW 50999, 'Faltan valores <<…>> por reemplazar en este script.', 1;

/* La carpeta de entrada ya viene en la semilla: C:\Confidencial\BANBAJ\486\ENTRADAS\<año>\<mes>\<día>\ (cfg.ARCHIVO.RUTA; antes la unidad Q:) */
UPDATE cfg.PARAMETRO SET VALOR = @oracle WHERE CLIENTE = '486' AND CLAVE = 'CYBER_ORACLE_ORIGEN';

/* Credenciales (se cifran al guardarse) */
INSERT INTO cfg.CAPTURA_CREDENCIAL (SISTEMA, USUARIO, CLAVE) VALUES ('CYBER_ORACLE', @usuario_ora, @clave_ora);
INSERT INTO cfg.CAPTURA_CREDENCIAL (SISTEMA, USUARIO, CLAVE) VALUES ('ZIP_RETIROS', N'zip', @clave_zip);

IF NULLIF(@usuario_sql, N'') IS NOT NULL
    INSERT INTO cfg.CAPTURA_CREDENCIAL (SISTEMA, USUARIO, CLAVE) VALUES ('CYBER_SQL', @usuario_sql, @clave_sql);
IF NULLIF(@usuario_pnm, N'') IS NOT NULL
    INSERT INTO cfg.CAPTURA_CREDENCIAL (SISTEMA, USUARIO, CLAVE) VALUES ('PNM_SQL', @usuario_pnm, @clave_pnm);

/* Servidores vinculados a los SQL Server de CYBER (50.53 quejas, 50.51 plan de numeración) y llenado del plan */
EXEC cfg.sp_telbaj_conectar;
SELECT TOP (1) 1 AS CONEXION_50_53 FROM OPENQUERY([192.168.50.53], 'select 1 as x');   -- si falla: proveedor (TELBAJ_PROVEEDOR) o credencial CYBER_SQL
SELECT TOP (1) 1 AS CONEXION_50_51 FROM OPENQUERY([192.168.50.51], 'select 1 as x');   -- si falla: credencial PNM_SQL
EXEC ops.sp_telefonos_refrescar_cyber;                       -- quejas (50.53) y plan de numeración (50.51); los mensajes salen en pantalla
SELECT COUNT(*) AS RANGOS_PLAN_NUMERACION FROM cfg.PLAN_NUMERACION;   -- debe ser > 0

/* Servidor vinculado a CYBER y prueba */
EXEC cfg.sp_cyber_conectar;
EXEC ops.sp_bajar_cyber 'STATUS', @solo_bajar = 1;          -- debe decir "STATUS: n registros bajados"

SELECT CLAVE, VALOR FROM cfg.PARAMETRO WHERE CLIENTE = '486' AND CLAVE IN ('CYBER_ORACLE_ORIGEN', 'RUTA_SALIDA', 'RUTA_7ZIP');
SELECT DISTINCT RUTA FROM cfg.ARCHIVO WHERE CLIENTE = '486';
SELECT SISTEMA, USUARIO, CLAVE FROM cfg.CAPTURA_CREDENCIAL;
