USE [BNABAJ_486];
/* =====================================================================
   Consultas de validación: saldos de temporada y llave del DAT
   ---------------------------------------------------------------------
   Solo lee; no cambia nada. Córrelo completo y manda el resultado de cada
   bloque (o el que falle).

   A. Saldos de temporada (SALDOS_TEMPORADA): si después de encenderla y
      correr una asignación o actualización los saldos del DAT no cambian,
      estos resultados dicen por qué:
        - sin renglones de SALDOS TEMPORADA en la bitácora: no están
          instalados los scripts 20, 24 y 60 o no ha corrido ningún proceso;
        - aviso "no viene la columna ...": el encabezado real del banco no
          es la columna de SALDO1 + ' ' + el mes;
        - columnas de temporada bien tomadas y saldos iguales: revisar
          CAMPOS_ACTUALIZA_EXISTENTES (debe traer SALDO1, SALDO2, SALDO3);
        - actualización con "cuentas que cambiaron: 0": la base maestra
          guardada (dat.BASE_MAESTRA_CUENTA) no trae las columnas de mes;
          se llena con la siguiente asignación de cada segmento.
   B. Llave del DAT: RIESGO es la llave única y CUENTA muestra la cuenta
      creada (en TDC la armada; en Consumo e Hipotecario el crédito).
   ===================================================================== */
SET NOCOUNT ON;
DECLARE @cliente VARCHAR(10) = '486';
DECLARE @asig INT = (SELECT MAX(ID_CORRIDA) FROM ops.CORRIDA WHERE CLIENTE = @cliente AND PROCESO = 'ASIG'),
        @act  INT = (SELECT MAX(ID_CORRIDA) FROM ops.CORRIDA WHERE CLIENTE = @cliente AND PROCESO = 'ACT');

/* ---------------- A1. Parámetros de temporada y de campos que se actualizan ---------------- */
SELECT N'A1. Parámetros' AS BLOQUE, CLAVE, VALOR
FROM cfg.PARAMETRO
WHERE CLIENTE = @cliente AND (CLAVE LIKE 'SALDOS_TEMPORADA%' OR CLAVE = 'CAMPOS_ACTUALIZA_EXISTENTES')
ORDER BY CLAVE;

/* ---------------- A2. Versión instalada: fecha de los procedimientos que aplican la temporada ---------------- */
SELECT N'A2. Procedimientos' AS BLOQUE, SCHEMA_NAME(schema_id) AS ESQUEMA, name AS OBJETO, modify_date AS MODIFICADO
FROM sys.objects
WHERE name IN ('sp_temporada_estado', 'sp_temporada_mapear', 'sp_temporada_ceros', 'sp_temporada_act', 'sp_cargar_archivo',
               'sp_base_maestra_cuenta_guardar', 'sp_homologar_entradas', 'sp_asig_existentes')
ORDER BY name;

/* ---------------- A3. Últimas corridas y lo que dejó el paso SALDOS TEMPORADA ---------------- */
SELECT TOP (30) N'A3. Corridas' AS BLOQUE, c.ID_CORRIDA, c.PROCESO, c.FECHA_PROCESO, c.INICIO, c.ESTATUS,
       b.ESTATUS AS TEMPORADA, b.REGISTROS, b.MENSAJE
FROM ops.CORRIDA c
LEFT JOIN ops.BITACORA b ON b.ID_CORRIDA = c.ID_CORRIDA AND b.PASO = 'SALDOS TEMPORADA'
WHERE c.CLIENTE = @cliente AND c.PROCESO IN ('ASIG', 'ACT')
ORDER BY c.ID_CORRIDA DESC, b.FECHA;

/* ---------------- A4. Última asignación: columnas que tomó y avisos ---------------- */
SELECT N'A4. Columnas tomadas (última asignación)' AS BLOQUE, t.*
FROM ops.TEMPORADA_SALDOS t WHERE t.ID_CORRIDA = @asig;
SELECT N'A4. Avisos de temporada (última asignación)' AS BLOQUE, CODIGO, TIPO, CAMPO, ESPERADO, EJEMPLOS
FROM ops.VALIDACION_ENTRADA WHERE ID_CORRIDA = @asig AND TIPO = 'TEMPORADA';
SELECT N'A4. Existentes actualizadas (última asignación)' AS BLOQUE, PASO, ESTATUS, REGISTROS, MENSAJE
FROM ops.BITACORA WHERE ID_CORRIDA = @asig AND PASO IN ('ASIG EXISTENTES', 'ASIG ALTA', 'ASIG UNIR LAYOUT') ORDER BY FECHA;

/* ---------------- A5. Columna de SALDO1 en la matriz (a esta se le agrega " NOVIEMBRE", " DICIEMBRE"...) ---------------- */
SELECT N'A5. Columna base de SALDO1' AS BLOQUE, a.CODIGO, a.GUARDAR_COMPLETO, a.LLAVE_DAT, c.PATRON_ENCABEZADO
FROM cfg.ARCHIVO a
JOIN cfg.ARCHIVO_COLUMNA c ON c.ID_ARCHIVO = a.ID_ARCHIVO AND c.CAMPO_DESTINO = 'SALDO1' AND c.ACTIVO = 1
WHERE a.CLIENTE = @cliente AND a.CODIGO IN ('MAESTRA_TDC', 'MAESTRA_CONSUMO');

/* ---------------- A6. Encabezados de saldos que traía la última base guardada de cada segmento ---------------- */
;WITH u AS (
    SELECT b.CODIGO, b.DATOS, ROW_NUMBER() OVER (PARTITION BY b.CODIGO ORDER BY b.FE_CARGA DESC) AS RN
    FROM dat.BASE_MAESTRA_CUENTA b WHERE b.CLIENTE = @cliente AND b.CODIGO IN ('MAESTRA_TDC', 'MAESTRA_CONSUMO'))
SELECT N'A6. Encabezados con PAGO o LIQUIDACION' AS BLOQUE, u.CODIGO, j.[key] AS ENCABEZADO
FROM u CROSS APPLY OPENJSON(u.DATOS) j
WHERE u.RN = 1 AND (j.[key] LIKE N'%PAGO%' OR j.[key] LIKE N'%LIQUIDACION%')
ORDER BY u.CODIGO, j.[key];

/* ---------------- A7. Base maestra guardada por cuenta: renglones y cuántos traen las columnas de mes ---------------- */
SELECT N'A7. Base maestra por cuenta' AS BLOQUE, CODIGO, COUNT(*) AS CUENTAS, MAX(ID_CORRIDA) AS ULT_CORRIDA, MAX(FE_CARGA) AS ULT_CARGA,
       SUM(CASE WHEN DATOS LIKE N'%NOVIEMBRE%' THEN 1 ELSE 0 END) AS CON_NOVIEMBRE,
       SUM(CASE WHEN DATOS LIKE N'%DICIEMBRE%' THEN 1 ELSE 0 END) AS CON_DICIEMBRE,
       SUM(CASE WHEN DATOS LIKE N'%ENERO%' THEN 1 ELSE 0 END) AS CON_ENERO,
       SUM(CASE WHEN DATOS LIKE N'%FEBRERO%' THEN 1 ELSE 0 END) AS CON_FEBRERO
FROM dat.BASE_MAESTRA_CUENTA WHERE CLIENTE = @cliente GROUP BY CODIGO;

/* ---------------- A8. Muestra del DAT de la última asignación: saldos y su renglón de la base ---------------- */
SELECT TOP (10) N'A8. Muestra TDC/Consumo (última asignación)' AS BLOQUE, d.SEGMENTO2, d.RIESGO, d.CUENTA, d.CUENTA2,
       d.SALDO1, d.SALDO2, d.SALDO3, d.ID_CORRIDA_ULT, d.FE_ULT_ACT
FROM dat.DAT_486 d
WHERE d.CLIENTE = @cliente AND d.SEGMENTO2 IN ('TDC', 'CONSUMO') AND d.ID_CORRIDA_ULT = @asig
ORDER BY d.SEGMENTO2, d.RIESGO;

/* ---------------- A9. Última actualización: cuentas que cambiaron por temporada y script a CYBER ---------------- */
SELECT N'A9. Cambios de temporada (última actualización)' AS BLOQUE, COUNT(*) AS CUENTAS,
       SUM(CASE WHEN ISNULL(SALDO1_ANT, -1) <> ISNULL(SALDO1, -1) THEN 1 ELSE 0 END) AS CAMBIA_SALDO1,
       SUM(CASE WHEN ISNULL(SALDO2_ANT, -1) <> ISNULL(SALDO2, -1) THEN 1 ELSE 0 END) AS CAMBIA_SALDO2
FROM ops.TEMPORADA_CAMBIO WHERE ID_CORRIDA = @act;
SELECT N'A9. Script ACT_PVS_REE con saldos (última actualización)' AS BLOQUE, COUNT(*) AS SENTENCIAS_U1ACTASIG
FROM ops.CYBER_SCRIPT WHERE ID_CORRIDA = @act AND SCRIPT = 'ACT_PVS_REE' AND SENTENCIA LIKE N'%u1actasig%';

/* ---------------- B. Llave del DAT ---------------- */
SELECT N'B1. Llave primaria del DAT (debe ser RIESGO)' AS BLOQUE, i.name AS INDICE, c.name AS COLUMNA
FROM sys.indexes i
JOIN sys.index_columns ic ON ic.object_id = i.object_id AND ic.index_id = i.index_id
JOIN sys.columns c ON c.object_id = ic.object_id AND c.column_id = ic.column_id
WHERE i.object_id = OBJECT_ID('dat.DAT_486') AND i.is_primary_key = 1;

SELECT N'B2. Revisión de la llave' AS BLOQUE, REVISION, N AS CUENTAS, CASE WHEN N = 0 THEN 'OK' ELSE 'REVISAR' END AS RESULTADO
FROM (VALUES
    (N'Sin RIESGO', (SELECT COUNT_BIG(*) FROM dat.DAT_486 WHERE CLIENTE = @cliente AND NULLIF(LTRIM(RTRIM(RIESGO)), '') IS NULL)),
    (N'RIESGO repetido', (SELECT COUNT_BIG(*) FROM (SELECT RIESGO FROM dat.DAT_486 WHERE CLIENTE = @cliente GROUP BY RIESGO HAVING COUNT(*) > 1) x)),
    (N'CUENTA distinta de la cuenta creada (CTA_BANCO)', (SELECT COUNT_BIG(*) FROM dat.DAT_486 WHERE CLIENTE = @cliente AND NULLIF(LTRIM(RTRIM(CTA_BANCO)), '') IS NOT NULL AND CUENTA <> LEFT(CTA_BANCO, 20))),
    (N'TDC sin CTA_BANCO', (SELECT COUNT_BIG(*) FROM dat.DAT_486 WHERE CLIENTE = @cliente AND SEGMENTO2 = 'TDC' AND CTA_BANCO IS NULL)),
    (N'TDC con CUENTA igual al RIESGO (la llave anterior)', (SELECT COUNT_BIG(*) FROM dat.DAT_486 WHERE CLIENTE = @cliente AND SEGMENTO2 = 'TDC' AND CUENTA = RIESGO AND ISNULL(CTA_BANCO, '') <> CUENTA))
) v(REVISION, N);

SELECT TOP (10) N'B3. Muestra TDC' AS BLOQUE, RIESGO, CUENTA, CTA_BANCO, CUENTA2, FOLIO
FROM dat.DAT_486 WHERE CLIENTE = @cliente AND SEGMENTO2 = 'TDC' ORDER BY ID_CORRIDA_ULT DESC, RIESGO;
SELECT TOP (5) N'B3. Muestra Consumo' AS BLOQUE, RIESGO, CUENTA, CTA_BANCO, CUENTA2, FOLIO
FROM dat.DAT_486 WHERE CLIENTE = @cliente AND SEGMENTO2 = 'CONSUMO' ORDER BY ID_CORRIDA_ULT DESC, RIESGO;

SELECT N'B4. Desde qué corrida se puede revertir' AS BLOQUE, VALOR AS ULTIMA_CORRIDA_QUE_YA_NO_SE_REVIERTE
FROM cfg.PARAMETRO WHERE CLIENTE = @cliente AND CLAVE = 'LLAVE_RIESGO_MIGRADA';
