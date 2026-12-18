/* =====================================================================
   Banbaj · Instalación 13 · Regresar la fecha de asignación de una corrida
   ---------------------------------------------------------------------
   Para una asignación que puso a las cuentas existentes de un segmento la
   fecha del día (paso "ASIG FECHAS MES" en la bitácora) sin ser la primera
   del mes. Regresa FE_ASIG, FE_REC y FE_REG a como estaban antes de esa
   corrida, tomándolas del respaldo del DAT que se sacó al iniciarla
   (ops.RESPALDO_DAT_486). Solo toca las cuentas que esa corrida cambió y
   que siguen con la fecha de la corrida. El cambio queda en el log del DAT
   (ops.DAT_CAMBIO_DIRECTO / ops.DAT_CAMBIO_DETALLE) con tu usuario.

   1. Pon el número de corrida en @corrida (la consulta de abajo ayuda a
      encontrarla) y córrelo tal cual: solo muestra qué cambiaría.
   2. Cambia @confirmar = 1 y vuelve a correrlo.
   3. Si el SCBSDOS de esa corrida ya se subió a CYBER con la fecha mala
      (U1ASIGDTE = FE_REC), @rehacer_scbsdos = 1 lo vuelve a generar y a
      escribir en su carpeta para subirlo de nuevo.

   Para encontrar la corrida:
     SELECT c.ID_CORRIDA, c.FECHA_PROCESO, c.INICIO, c.ESTATUS, b.REGISTROS, b.MENSAJE
     FROM ops.BITACORA b JOIN ops.CORRIDA c ON c.ID_CORRIDA = b.ID_CORRIDA
     WHERE b.PASO = 'ASIG FECHAS MES' ORDER BY b.ID DESC;
   ===================================================================== */
USE [BNABAJ_486];
GO
DECLARE @corrida INT = NULL,              -- <<número de corrida>>
        @confirmar BIT = 0,
        @rehacer_scbsdos BIT = 0;

DECLARE @fecha DATE, @n INT, @msg NVARCHAR(4000);
IF @corrida IS NULL THROW 50990, 'Pon el número de corrida en @corrida.', 1;
SELECT @fecha = FECHA_PROCESO FROM ops.CORRIDA WHERE ID_CORRIDA = @corrida AND PROCESO = 'ASIG';
IF @fecha IS NULL THROW 50991, 'Esa corrida no existe o no es una asignación.', 1;
IF NOT EXISTS (SELECT 1 FROM ops.BITACORA WHERE ID_CORRIDA = @corrida AND PASO = 'ASIG FECHAS MES')
    THROW 50992, 'Esa corrida no cambió fechas de cuentas existentes (no tiene el paso ASIG FECHAS MES).', 1;
IF NOT EXISTS (SELECT 1 FROM ops.RESPALDO_DAT_486 WHERE ID_CORRIDA_RESPALDO = @corrida)
    THROW 50993, 'Ya no está el respaldo del DAT de esa corrida (se guardan los últimos RESPALDOS_A_CONSERVAR).', 1;

/* Cuentas a regresar: las que esa corrida cambió (ID_CORRIDA_ULT o la fecha de la corrida) y que antes tenían otra fecha */
SELECT d.RIESGO, d.SEGMENTO2, d.FE_ASIG AS FE_ASIG_AHORA, r.FE_ASIG AS FE_ASIG_ANTES, d.FE_REC AS FE_REC_AHORA, r.FE_REC AS FE_REC_ANTES,
       d.FE_REG AS FE_REG_AHORA, r.FE_REG AS FE_REG_ANTES
INTO #regresar
FROM dat.DAT_486 d
JOIN ops.RESPALDO_DAT_486 r ON r.ID_CORRIDA_RESPALDO = @corrida AND r.RIESGO = d.RIESGO
WHERE d.FE_ASIG = @fecha AND d.FE_REC = @fecha
  AND (ISNULL(r.FE_ASIG, '19000101') <> @fecha OR ISNULL(r.FE_REC, '19000101') <> @fecha);

SELECT SEGMENTO2, COUNT(*) AS CUENTAS, MIN(FE_ASIG_ANTES) AS FE_ASIG_ANTES_DESDE, MAX(FE_ASIG_ANTES) AS FE_ASIG_ANTES_HASTA, @fecha AS FE_ASIG_AHORA
FROM #regresar GROUP BY SEGMENTO2 ORDER BY SEGMENTO2;

IF @confirmar = 0
BEGIN
    SELECT TOP (20) * FROM #regresar ORDER BY RIESGO;
    PRINT 'Vista previa: no se cambió nada. Cambia @confirmar = 1 para aplicar.';
    RETURN;
END;

UPDATE d SET d.FE_ASIG = x.FE_ASIG_ANTES, d.FE_REC = x.FE_REC_ANTES, d.FE_REG = x.FE_REG_ANTES, d.FE_ULT_ACT = SYSDATETIME()
FROM dat.DAT_486 d JOIN #regresar x ON x.RIESGO = d.RIESGO;
SET @n = @@ROWCOUNT;
SET @msg = CONCAT(N'Fechas de asignación regresadas a como estaban antes de la corrida (no era la primera del mes): ', @n, N' cuentas. Por ', ORIGINAL_LOGIN());
EXEC ops.sp_log @corrida, 'ASIG FECHAS CORREGIDAS', 'OK', @n, @msg;
PRINT @msg;

IF @rehacer_scbsdos = 1
BEGIN
    EXEC ops.sp_generar_salida @corrida, 'SCBSDOS';
    EXEC ops.sp_exportar_salidas @id_corrida = @corrida, @solo = N'SCBSDOS', @sin_scripts = 1;
    PRINT 'SCBSDOS de la corrida vuelto a generar y escrito en su carpeta: súbelo a CYBER.';
END;
GO
