/* =====================================================================
   Banbaj · Instalación 15 · Alinear los folios del DAT con los de Fox
   ---------------------------------------------------------------------
   Mientras Fox y SQL Server corren en paralelo, cada uno da folio a las
   cuentas nuevas. Hasta el 31/12/2026 SQL Server las numeraba por segmento
   y riesgo, y Fox (paso.prg) en el orden de la base: TDC, CONSUMO,
   HIPOTECARIO y, dentro de cada una, el renglón del archivo. Desde la
   versión del 31/12 SQL Server sigue el mismo orden. Este script corrige las
   cuentas que ya quedaron con otro folio y deja el consecutivo igual que tab7.

   1. En Fox, saca el DAT con riesgo y folio a c:\486.csv del servidor de SQL:
        USE O:\DAT\GPO1\486\DAT
        COPY TO C:\486.csv FIELDS RIESGO, FOLIO TYPE CSV
      (y anota el último folio de O:\DAT\GPO1\486\tab7 en @tab7).
   2. Córrelo tal cual: carga el archivo y muestra qué cambiaría.
   3. Con @confirmar = 1 cambia FOLIO y CUENTA2 en el DAT, en la historia de
      folios (renglón activo) y en los teléfonos erróneos, y pone el
      consecutivo en @tab7. Queda en el log del DAT con tu usuario.
   ===================================================================== */
USE [BNABAJ_486];
GO
DECLARE @confirmar BIT = 0,
        @cargar    BIT = 1,              -- 0 si ya cargaste el archivo con ops.sp_cargar_cruce_486
        @archivo   NVARCHAR(500) = N'c:\486.csv',
        @tab7      INT = NULL,           -- último folio de tab7 en Fox (NULL = el mayor folio del archivo)
        @codepage  VARCHAR(10) = 'ACP';

DECLARE @c_riesgo SYSNAME, @c_folio SYSNAME, @sql NVARCHAR(MAX), @n INT, @msg NVARCHAR(4000), @prefijo VARCHAR(10);
SET @prefijo = ISNULL(cfg.fn_param('486', 'PREFIJO_CUENTA2'), '486-');

IF @cargar = 1 EXEC ops.sp_cargar_cruce_486 @archivo = @archivo, @codepage = @codepage;

SELECT @c_riesgo = MAX(CASE WHEN UPPER(LTRIM(RTRIM(ENCABEZADO))) = 'RIESGO' THEN COLUMNA END),
       @c_folio  = MAX(CASE WHEN UPPER(LTRIM(RTRIM(ENCABEZADO))) = 'FOLIO'  THEN COLUMNA END)
FROM dat.CRUCE_486_COLUMNA;
IF @c_riesgo IS NULL OR @c_folio IS NULL THROW 51501, 'El archivo debe traer las columnas RIESGO y FOLIO (COPY TO C:\486.csv FIELDS RIESGO, FOLIO TYPE CSV).', 1;

DROP TABLE IF EXISTS #fox;
CREATE TABLE #fox (RIESGO VARCHAR(35) NOT NULL, FOLIO INT NOT NULL);
SET @sql = N'INSERT INTO #fox (RIESGO, FOLIO) SELECT LTRIM(RTRIM(' + QUOTENAME(@c_riesgo) + N')), TRY_CONVERT(INT, LTRIM(RTRIM(' + QUOTENAME(@c_folio) + N')))
             FROM dat.CRUCE_486 WHERE NULLIF(LTRIM(RTRIM(' + QUOTENAME(@c_riesgo) + N')), '''') IS NOT NULL AND TRY_CONVERT(INT, LTRIM(RTRIM(' + QUOTENAME(@c_folio) + N'))) > 0;';
EXEC (@sql);

/* Revisión del archivo: riesgo o folio repetido en Fox */
IF EXISTS (SELECT 1 FROM #fox GROUP BY RIESGO HAVING COUNT(*) > 1) OR EXISTS (SELECT 1 FROM #fox GROUP BY FOLIO HAVING COUNT(*) > 1)
BEGIN
    SELECT 'REPETIDO EN EL ARCHIVO DE FOX' AS QUE, RIESGO, FOLIO FROM #fox
    WHERE RIESGO IN (SELECT RIESGO FROM #fox GROUP BY RIESGO HAVING COUNT(*) > 1) OR FOLIO IN (SELECT FOLIO FROM #fox GROUP BY FOLIO HAVING COUNT(*) > 1)
    ORDER BY RIESGO;
    THROW 51502, 'El archivo de Fox trae riesgos o folios repetidos; revísalo antes de alinear.', 1;
END;

DROP TABLE IF EXISTS #dif;
SELECT d.RIESGO, d.SEGMENTO2, d.FE_ASIG, d.FOLIO AS FOLIO_SQL, d.CUENTA2 AS CUENTA2_SQL, f.FOLIO AS FOLIO_FOX,
       CAST(@prefijo + CAST(f.FOLIO AS VARCHAR(10)) AS VARCHAR(28)) AS CUENTA2_FOX
INTO #dif
FROM dat.DAT_486 d
JOIN #fox f ON f.RIESGO = d.RIESGO
WHERE TRY_CONVERT(INT, d.FOLIO) IS NULL OR TRY_CONVERT(INT, d.FOLIO) <> f.FOLIO;

SELECT 'CUENTAS EN LOS DOS' AS QUE, COUNT(*) AS CUENTAS FROM dat.DAT_486 d JOIN #fox f ON f.RIESGO = d.RIESGO
UNION ALL SELECT 'CON FOLIO DISTINTO (se corrigen)', COUNT(*) FROM #dif
UNION ALL SELECT 'SOLO EN NUESTRO DAT (no se tocan)', COUNT(*) FROM dat.DAT_486 d WHERE NOT EXISTS (SELECT 1 FROM #fox f WHERE f.RIESGO = d.RIESGO)
UNION ALL SELECT 'SOLO EN EL DAT DE FOX', COUNT(*) FROM #fox f WHERE NOT EXISTS (SELECT 1 FROM dat.DAT_486 d WHERE d.RIESGO = f.RIESGO);

SELECT SEGMENTO2, FE_ASIG, RIESGO, CUENTA2_SQL, CUENTA2_FOX FROM #dif ORDER BY FE_ASIG, FOLIO_FOX;

/* Choque: el folio de Fox lo tiene en nuestro DAT otra cuenta que no se va a mover */
DROP TABLE IF EXISTS #choque;
SELECT x.RIESGO, x.CUENTA2_FOX, d.RIESGO AS RIESGO_QUE_LO_TIENE
INTO #choque
FROM #dif x
JOIN dat.DAT_486 d ON d.CUENTA2 = x.CUENTA2_FOX AND d.RIESGO <> x.RIESGO
WHERE NOT EXISTS (SELECT 1 FROM #dif y WHERE y.RIESGO = d.RIESGO);
IF EXISTS (SELECT 1 FROM #choque)
BEGIN
    SELECT 'EL FOLIO DE FOX YA LO TIENE OTRA CUENTA' AS QUE, * FROM #choque;
    IF @confirmar = 1 THROW 51503, 'Hay folios de Fox que en nuestro DAT tiene otra cuenta que no está en el archivo; revisa el listado.', 1;
END;

SELECT 'CONSECUTIVO' AS QUE, (SELECT ULTIMO_FOLIO FROM dat.FOLIO_CONSECUTIVO WHERE CLIENTE = '486') AS SQL_SERVER,
       COALESCE(@tab7, (SELECT MAX(FOLIO) FROM #fox)) AS FOX;

IF @confirmar = 1
BEGIN
    BEGIN TRAN;
    UPDATE d SET d.FOLIO = CAST(x.FOLIO_FOX AS VARCHAR(10)), d.CUENTA2 = x.CUENTA2_FOX, d.FE_ULT_ACT = SYSDATETIME()
    FROM dat.DAT_486 d JOIN #dif x ON x.RIESGO = d.RIESGO;
    SET @n = @@ROWCOUNT;

    UPDATE h SET h.FOLIO = x.FOLIO_FOX, h.CUENTA2 = x.CUENTA2_FOX
    FROM dat.HISTORIA_FOLIO h JOIN #dif x ON x.RIESGO = h.CUENTA
    WHERE h.CLIENTE = '486' AND h.ESTATUS = 'A';

    UPDATE t SET t.CUENTA2 = x.CUENTA2_FOX
    FROM ops.TELEFONO_ERRONEO t JOIN #dif x ON x.CUENTA2_SQL = t.CUENTA2
    WHERE t.CLIENTE = '486'
      AND NOT EXISTS (SELECT 1 FROM ops.TELEFONO_ERRONEO z WHERE z.CLIENTE = '486' AND z.CUENTA2 = x.CUENTA2_FOX AND z.TELEFONO = t.TELEFONO);

    UPDATE dat.FOLIO_CONSECUTIVO SET ULTIMO_FOLIO = COALESCE(@tab7, (SELECT MAX(FOLIO) FROM #fox)), FE_ACT = SYSDATETIME()
    WHERE CLIENTE = '486';
    COMMIT;

    SET @msg = CONCAT(N'Folios alineados con Fox: ', @n, N' cuentas; consecutivo = ', COALESCE(@tab7, (SELECT MAX(FOLIO) FROM #fox)), N'. Por ', ORIGINAL_LOGIN());
    PRINT @msg;
    PRINT 'Si estas cuentas ya se mandaron a CYBER con el folio de SQL Server, avisa: CYBER debe quedarse con el de Fox.';
END
ELSE
    PRINT 'Solo se muestra. Para aplicar: @confirmar = 1 (y @tab7 con el último folio de tab7).';
GO
