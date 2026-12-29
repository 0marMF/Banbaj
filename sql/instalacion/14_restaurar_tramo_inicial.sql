/* =====================================================================
   Banbaj · Instalación 14 · Regresar el TRAMO (SEG_CICLO) al del alta de la cuenta
   ---------------------------------------------------------------------
   Hasta el 29/12/2026 cada asignación le cambiaba el TRAMO a las cuentas
   que ya estaban en el DAT (TRAMO venía en CAMPOS_ACTUALIZA_EXISTENTES).
   Operación lo ve como SEG_CICLO y debe quedarse con el tramo de la base
   con que entró la cuenta (alta o goteo). El que cambia es SEG (saldos).
   Correo "ACTUALIZACION DE ETIQUETA" del 29/12/2026, ej. crédito 1000314026:
   asignado el 02/12/2026 con 60-89 y en el DAT ya decía 90+.

   De dónde sale el tramo correcto: del SCBSDOS de la asignación que dio de
   alta el folio (DAT.ID_CORRIDA_ALTA o dat.HISTORIA_FOLIO; ops.SALIDA_LINEA,
   columna U1ESTRATG2 = TRAMO). Ese SCBSDOS se escribió el día del alta, con
   el tramo de esa base. Se guardan los últimos RETENCION_SALIDAS_DIAS (90):
   las cuentas dadas de alta antes no se tocan y se listan aparte.

   1. Córrelo tal cual: solo muestra qué cambiaría (y las que no se pueden revisar).
   2. Cambia @confirmar = 1 y vuelve a correrlo. El cambio queda en el log del
      DAT (ops.DAT_CAMBIO_DIRECTO / ops.DAT_CAMBIO_DETALLE) con tu usuario.
   3. @rehacer_scbsdos = 1 genera un SCBSDOS fuera de proceso
      (ops.sp_regenerar_scbsdos) para subirlo a CYBER: U1ESTRATG2 también
      quedó con el tramo nuevo en CYBER.
   ===================================================================== */
USE [BNABAJ_486];
GO
DECLARE @confirmar BIT = 0,
        @rehacer_scbsdos BIT = 0;

DECLARE @p_cta INT, @w_cta INT, @p_tra INT, @w_tra INT, @n INT, @id_eti INT;
/* Posición de CUENTA y de U1ESTRATG2 en el SCBSDOS (según cfg.SALIDA) */
SELECT @p_cta = 1 + ISNULL((SELECT SUM(ANCHO) FROM cfg.SALIDA WHERE CLIENTE = '486' AND ARCHIVO = 'SCBSDOS' AND ORDEN < s.ORDEN), 0), @w_cta = s.ANCHO
FROM cfg.SALIDA s WHERE s.CLIENTE = '486' AND s.ARCHIVO = 'SCBSDOS' AND s.EXPRESION = 'd.CUENTA2';
SELECT @p_tra = 1 + ISNULL((SELECT SUM(ANCHO) FROM cfg.SALIDA WHERE CLIENTE = '486' AND ARCHIVO = 'SCBSDOS' AND ORDEN < s.ORDEN), 0), @w_tra = s.ANCHO
FROM cfg.SALIDA s WHERE s.CLIENTE = '486' AND s.ARCHIVO = 'SCBSDOS' AND s.EXPRESION = 'd.TRAMO';
IF @p_cta IS NULL OR @p_tra IS NULL THROW 51401, 'No encontré CUENTA (d.CUENTA2) o U1ESTRATG2 (d.TRAMO) en cfg.SALIDA del SCBSDOS.', 1;

/* Tramo de cada cuenta en el SCBSDOS de cada asignación OK */
DROP TABLE IF EXISTS #scb;
SELECT c.ID_CORRIDA, c.FECHA_PROCESO,
       CAST(RTRIM(SUBSTRING(s.LINEA, @p_cta, @w_cta)) AS VARCHAR(40)) AS CUENTA2,
       CAST(RTRIM(SUBSTRING(s.LINEA, @p_tra, @w_tra)) AS VARCHAR(25)) AS TRAMO
INTO #scb
FROM ops.SALIDA_LINEA s
JOIN ops.CORRIDA c ON c.ID_CORRIDA = s.ID_CORRIDA AND c.CLIENTE = '486' AND c.PROCESO = 'ASIG' AND c.ESTATUS = 'OK'
WHERE s.ARCHIVO = 'SCBSDOS';
CREATE INDEX IX_scb ON #scb (CUENTA2, FECHA_PROCESO, ID_CORRIDA);

/* Para cada cuenta, el del SCBSDOS de la corrida que dio de alta su folio actual */
DROP TABLE IF EXISTS #tramo;
SELECT d.RIESGO, d.CUENTA2, d.FOLIO, d.SEGMENTO2, h.FE_ALTA, d.TRAMO AS TRAMO_AHORA, LEFT(x.TRAMO, 20) AS TRAMO_ASIGNACION, x.ID_CORRIDA
INTO #tramo
FROM dat.DAT_486 d
OUTER APPLY (SELECT TOP (1) hf.ID_CORRIDA_ALTA, hf.FE_ALTA FROM dat.HISTORIA_FOLIO hf
             WHERE hf.CLIENTE = '486' AND hf.CUENTA2 = d.CUENTA2 AND hf.ESTATUS = 'A' ORDER BY hf.ID DESC) h
OUTER APPLY (SELECT TOP (1) s.TRAMO, s.ID_CORRIDA FROM #scb s WHERE s.CUENTA2 = d.CUENTA2 AND s.ID_CORRIDA = COALESCE(d.ID_CORRIDA_ALTA, h.ID_CORRIDA_ALTA)) x;

SELECT 'A CORREGIR' AS QUE, COUNT(*) AS CUENTAS FROM #tramo WHERE ID_CORRIDA IS NOT NULL AND ISNULL(TRAMO_AHORA, '') <> ISNULL(TRAMO_ASIGNACION, '')
UNION ALL SELECT 'YA ESTAN BIEN', COUNT(*) FROM #tramo WHERE ID_CORRIDA IS NOT NULL AND ISNULL(TRAMO_AHORA, '') = ISNULL(TRAMO_ASIGNACION, '')
UNION ALL SELECT 'SIN SCBSDOS DE SU ALTA (alta de hace más de 90 días o migrada; no se tocan)', COUNT(*) FROM #tramo WHERE ID_CORRIDA IS NULL;

SELECT SEGMENTO2, FOLIO, CUENTA2, RIESGO, FE_ALTA, TRAMO_AHORA, TRAMO_ASIGNACION AS TRAMO_ALTA, ID_CORRIDA AS CORRIDA_ALTA
FROM #tramo WHERE ID_CORRIDA IS NOT NULL AND ISNULL(TRAMO_AHORA, '') <> ISNULL(TRAMO_ASIGNACION, '')
ORDER BY SEGMENTO2, FE_ALTA, CUENTA2;

SELECT SEGMENTO2, FE_ALTA, COUNT(*) AS CUENTAS_SIN_REVISAR FROM #tramo WHERE ID_CORRIDA IS NULL GROUP BY SEGMENTO2, FE_ALTA ORDER BY SEGMENTO2, FE_ALTA;

IF @confirmar = 1
BEGIN
    UPDATE d SET d.TRAMO = NULLIF(t.TRAMO_ASIGNACION, ''), d.FE_ULT_ACT = SYSDATETIME()
    FROM dat.DAT_486 d JOIN #tramo t ON t.RIESGO = d.RIESGO
    WHERE t.ID_CORRIDA IS NOT NULL AND ISNULL(t.TRAMO_AHORA, '') <> ISNULL(t.TRAMO_ASIGNACION, '');
    SET @n = @@ROWCOUNT;
    DECLARE @msg NVARCHAR(4000) = CONCAT(N'TRAMO (SEG_CICLO) regresado al del alta en ', @n, N' cuentas. Por ', ORIGINAL_LOGIN());
    PRINT @msg;
    IF @rehacer_scbsdos = 1 AND @n > 0
    BEGIN
        EXEC ops.sp_regenerar_scbsdos @motivo = N'TRAMO (SEG_CICLO) regresado al del alta', @id_corrida = @id_eti OUTPUT;
        EXEC ops.sp_log @id_eti, 'TRAMO RESTAURADO', 'OK', @n, @msg;
        PRINT CONCAT('SCBSDOS fuera de proceso: corrida ', @id_eti, '. Súbelo a CYBER desde la carpeta de esa corrida.');
    END;
END
ELSE
    PRINT 'Solo se muestra. Para aplicar: @confirmar = 1 (y @rehacer_scbsdos = 1 para subir el tramo correcto a CYBER).';
GO
