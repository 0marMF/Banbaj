USE [BNABAJ_486];
/* =====================================================================
   Limpieza de las salidas que ya no se usan (dic-2026)
   ---------------------------------------------------------------------
   Desde dic-2026 todo lo que genera Banbaj queda en la carpeta de cada
   corrida (<RUTA_SALIDA>\<AAAAMMDD>_corrida<ID>\), incluido el ZIP de
   retiros. Ya no se escribe en Q: ni en \\192.168.50.1\Cyber_00:
     - el DAT para MIS (DAT486_<fecha>.csv) ya no se genera;
     - la devolución MX_G1MCT_DVBJIG_* ya no se genera: AEM toma los
       retiros del día de su vista aem.RETIROS_HOY.

   Este script borra lo que quedó de eso en la base:
     Parámetros   RUTA_MIS, CARPETA_ZIP, RUTA_DEVOLUCION_CYBER
     Salidas      cfg.SALIDA_ARCHIVO y cfg.SALIDA de DAT_MIS_* y DEVOL_CYBER
     Líneas       ops.SALIDA_LINEA de esos archivos en corridas pasadas
                  (traen datos de clientes)
     Vista        ops.v_DAT_486_MIS (solo la usaba el DAT para MIS)
   y, si lo pides con @borrar_zips_c = 1, los ZIP viejos de retiros que
   quedaron en C:\ (C:\RETIROS_PAG_486_*.zip).

   No toca el DAT, el histórico, la bitácora (los pasos RETIRO DEVOL CYBER
   de corridas pasadas se quedan como historia), los scripts de CYBER ni
   la carpeta de MIS en Q: (esa es de MIS: si quieren, ellos borran los
   DAT486_*.csv viejos).

   Se puede correr cuantas veces quieras: si ya no hay nada, no hace nada.
   La semilla (sql/90_semilla_486.sql) ya no crea estos parámetros ni salidas.

   Cómo se corre:
     1. Con @confirmar = 0 (como viene): solo muestra lo que borraría.
     2. Cambia @confirmar a 1 y vuelve a correrlo.
   Se detiene sin borrar nada si hay una corrida en proceso.
   Errores 50960-50969
   ===================================================================== */
SET NOCOUNT ON;
SET XACT_ABORT ON;
DECLARE @confirmar BIT = 0;          -- 0 = vista previa; 1 = borrar
DECLARE @borrar_zips_c BIT = 0;      -- 1 = también borra C:\RETIROS_PAG_486_*.zip (necesita xp_cmdshell)

DECLARE @cliente VARCHAR(10) = '486', @accion NVARCHAR(20), @cmd NVARCHAR(400), @n_zip INT = 0;
SET @accion = CASE WHEN @confirmar = 1 THEN N'se borra' ELSE N'se borraría' END;

IF EXISTS (SELECT 1 FROM ops.CORRIDA WHERE CLIENTE = @cliente AND ESTATUS = 'EN_PROCESO')
    THROW 50960, 'Hay una corrida en proceso; espera a que termine.', 1;

DECLARE @salidas TABLE (ARCHIVO VARCHAR(50) PRIMARY KEY);
INSERT INTO @salidas (ARCHIVO)
SELECT ARCHIVO FROM cfg.SALIDA_ARCHIVO WHERE CLIENTE = @cliente AND (ARCHIVO LIKE 'DAT[_]MIS[_]%' OR ARCHIVO = 'DEVOL_CYBER')
UNION SELECT ARCHIVO FROM cfg.SALIDA WHERE CLIENTE = @cliente AND (ARCHIVO LIKE 'DAT[_]MIS[_]%' OR ARCHIVO = 'DEVOL_CYBER')
UNION SELECT DISTINCT ARCHIVO FROM ops.SALIDA_LINEA WHERE ARCHIVO LIKE 'DAT[_]MIS[_]%' OR ARCHIVO = 'DEVOL_CYBER';

/* ZIP viejos en C:\ */
DECLARE @zips TABLE (LINEA NVARCHAR(4000) NULL);
IF @borrar_zips_c = 1
BEGIN
    IF (SELECT CAST(value_in_use AS INT) FROM sys.configurations WHERE name = N'xp_cmdshell') = 1
    BEGIN
        INSERT INTO @zips EXEC master.dbo.xp_cmdshell N'dir /b C:\RETIROS_PAG_486_*.zip';
        DELETE FROM @zips WHERE LINEA IS NULL OR LINEA NOT LIKE N'RETIROS[_]PAG[_]486[_]%.zip';
        SET @n_zip = (SELECT COUNT(*) FROM @zips);
    END
    ELSE
        PRINT 'xp_cmdshell está apagado: los ZIP viejos de C:\ no se revisan; bórralos a mano (C:\RETIROS_PAG_486_*.zip).';
END;

/* Qué se borra */
SELECT N'Parámetro' AS TIPO, CLAVE AS QUE, VALOR AS DETALLE, @accion AS ACCION
FROM cfg.PARAMETRO WHERE CLIENTE = @cliente AND CLAVE IN ('RUTA_MIS', 'CARPETA_ZIP', 'RUTA_DEVOLUCION_CYBER')
UNION ALL
SELECT N'Salida', s.ARCHIVO,
       CONCAT((SELECT COUNT(*) FROM cfg.SALIDA c WHERE c.CLIENTE = @cliente AND c.ARCHIVO = s.ARCHIVO), N' campos · ',
              (SELECT COUNT(*) FROM ops.SALIDA_LINEA l WHERE l.ARCHIVO = s.ARCHIVO), N' líneas de corridas pasadas'),
       @accion
FROM @salidas s
UNION ALL
SELECT N'Vista', N'ops.v_DAT_486_MIS', NULL, @accion WHERE OBJECT_ID('ops.v_DAT_486_MIS', 'V') IS NOT NULL
UNION ALL
SELECT N'ZIP en C:\', N'C:\' + LINEA, NULL, @accion FROM @zips;

IF @confirmar = 0
BEGIN
    SELECT N'VISTA PREVIA' AS RESULTADO,
           N'Cambia @confirmar a 1 y vuelve a correr el script' + CASE WHEN @borrar_zips_c = 0 THEN N' (con @borrar_zips_c = 1 también revisa los ZIP viejos de C:\).' ELSE N'.' END AS NOTA;
    RETURN;
END;

BEGIN TRANSACTION;
DELETE FROM ops.SALIDA_LINEA WHERE ARCHIVO IN (SELECT ARCHIVO FROM @salidas);
DELETE FROM cfg.SALIDA WHERE CLIENTE = @cliente AND ARCHIVO IN (SELECT ARCHIVO FROM @salidas);
DELETE FROM cfg.SALIDA_ARCHIVO WHERE CLIENTE = @cliente AND ARCHIVO IN (SELECT ARCHIVO FROM @salidas);
DELETE FROM cfg.PARAMETRO WHERE CLIENTE = @cliente AND CLAVE IN ('RUTA_MIS', 'CARPETA_ZIP', 'RUTA_DEVOLUCION_CYBER');
IF OBJECT_ID('ops.v_DAT_486_MIS', 'V') IS NOT NULL DROP VIEW ops.v_DAT_486_MIS;
COMMIT TRANSACTION;

IF @n_zip > 0
BEGIN
    EXEC master.dbo.xp_cmdshell N'del /q C:\RETIROS_PAG_486_*.zip', NO_OUTPUT;
END;

SELECT N'SALIDAS LIMPIAS' AS RESULTADO,
       (SELECT COUNT(*) FROM @salidas) AS SALIDAS_BORRADAS,
       @n_zip AS ZIP_BORRADOS_EN_C,
       N'Desde ahora todo queda en <RUTA_SALIDA>\<AAAAMMDD>_corrida<ID>\. Si había ZIP viejos en C:\ y no los borró el script, bórralos a mano: traen datos de clientes.' AS NOTA;
