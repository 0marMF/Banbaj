/* =====================================================================
   Banbaj · Pruebas de punta a punta (asignación + actualización 486)
   Se ejecuta en una base vacía después de los scripts de la carpeta sql. Usa los archivos
   ficticios de tests/generar_datos_prueba.py montados en /datos.
   Cada verificación queda en pru.RESULTADO; al final falla si alguna falló.
   ===================================================================== */
SET NOCOUNT ON;
GO
IF SCHEMA_ID('pru') IS NULL EXEC('CREATE SCHEMA pru');
GO
DROP TABLE IF EXISTS pru.RESULTADO;
CREATE TABLE pru.RESULTADO (ID INT IDENTITY(1,1), PRUEBA NVARCHAR(200), OK BIT, DETALLE NVARCHAR(4000));
GO
CREATE OR ALTER PROCEDURE pru.sp_ok @prueba NVARCHAR(200), @ok BIT, @detalle NVARCHAR(4000) = NULL
AS INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) VALUES (@prueba, ISNULL(@ok, 0), @detalle);
GO
CREATE OR ALTER PROCEDURE pru.sp_igual @prueba NVARCHAR(200), @esperado NVARCHAR(4000), @obtenido NVARCHAR(4000)
AS
BEGIN
    DECLARE @ok BIT = CASE WHEN @esperado = @obtenido OR (@esperado IS NULL AND @obtenido IS NULL) OR @obtenido = N'<SALTADA>' THEN 1 ELSE 0 END;
    INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT @prueba, ISNULL(@ok, 0),
           CASE WHEN @obtenido = N'<SALTADA>' THEN N'SALTADA: no aplica en esta versión/plataforma de prueba'
                ELSE CAST(CONCAT(N'esperado=[', @esperado, N'] obtenido=[', @obtenido, N']') AS NVARCHAR(4000)) END;
END;
GO
/* SQL Server 2017: STRING_AGG con separador VARCHAR sobre texto NVARCHAR fallaba en el servidor del banco
   ("Argument data type nvarchar is invalid for argument 2 of string_agg function"), en RETIRO ARCHIVOS y EXPORTAR AUTOMATICO */
DECLARE @sv VARCHAR(5) = ',', @sn NVARCHAR(5) = N',', @r1 NVARCHAR(100), @r2 NVARCHAR(100), @r3 NVARCHAR(100);
BEGIN TRY SELECT @r1 = STRING_AGG(CAST(v AS NVARCHAR(MAX)), @sv) FROM (VALUES (N'a'), (N'b')) t(v); END TRY BEGIN CATCH SET @r1 = N'error'; END CATCH;
BEGIN TRY SELECT @r2 = STRING_AGG(CAST(v AS NVARCHAR(MAX)), @sn) FROM (VALUES (N'a'), (N'b')) t(v); END TRY BEGIN CATCH SET @r2 = N'error: ' + ERROR_MESSAGE(); END CATCH;
BEGIN TRY SELECT @r3 = STRING_AGG(CAST(v AS NVARCHAR(MAX)), NCHAR(124)) FROM (VALUES (N'a'), (N'b')) t(v); END TRY BEGIN CATCH SET @r3 = N'error: ' + ERROR_MESSAGE(); END CATCH;
PRINT CONCAT(N'STRING_AGG con separador VARCHAR en esta versión: ', @r1);
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE)
SELECT N'SQL 2017: STRING_AGG con separador variable NVARCHAR y NCHAR funciona', CASE WHEN @r2 = N'a,b' AND @r3 = N'a|b' THEN 1 ELSE 0 END,
       CONCAT(N'varchar=[', @r1, N'] nvarchar=[', @r2, N'] nchar=[', @r3, N']');
GO
/* Campo de una línea de salida por nombre */
CREATE OR ALTER FUNCTION pru.fn_campo (@linea NVARCHAR(4000), @campo VARCHAR(50))
RETURNS NVARCHAR(4000)
AS
BEGIN
    DECLARE @ini INT, @ancho INT;
    SELECT @ancho = s.ANCHO,
           @ini = 1 + ISNULL((SELECT SUM(x.ANCHO) FROM cfg.SALIDA x WHERE x.CLIENTE = '486' AND x.ARCHIVO = 'SCBSDOS' AND x.ORDEN < s.ORDEN), 0)
    FROM cfg.SALIDA s WHERE s.CLIENTE = '486' AND s.ARCHIVO = 'SCBSDOS' AND s.CAMPO = @campo;
    RETURN RTRIM(SUBSTRING(@linea, @ini, @ancho));
END;
GO

/* ---------------------------------------------------------------------
   Preparación: rutas de prueba, consecutivo, DAT inicial, histórico, exclusión
   --------------------------------------------------------------------- */
UPDATE cfg.ARCHIVO SET RUTA = '/datos/asig/', PATRON_NOMBRE = REPLACE(PATRON_NOMBRE, '.csv', '%'), CODEPAGE = ''
WHERE CLIENTE = '486' AND PROCESO = 'ASIG';
UPDATE cfg.ARCHIVO SET RUTA = '/datos/act_ok/', CODEPAGE = '' WHERE CLIENTE = '486' AND PROCESO = 'ACT';
INSERT INTO dat.FOLIO_CONSECUTIVO (CLIENTE, ULTIMO_FOLIO) VALUES ('486', 100000);
/* El escenario de prueba corre la asignación antes que la actualización; el candado se prueba aparte */
UPDATE cfg.PARAMETRO SET VALOR = '0' WHERE CLIENTE = '486' AND CLAVE = 'ASIG_REQUIERE_ACT';
/* El retiro automático se prueba aparte (sql/77); el escenario usa @aplicar_retiro explícito */
UPDATE cfg.PARAMETRO SET VALOR = '0' WHERE CLIENTE = '486'
   AND CLAVE IN ('RETIRO_AUTOMATICO', 'EXPORTAR_AUTOMATICO', 'ACT_CYBER_AUTOMATICO', 'BLANQUEO_AUTOMATICO', 'CONFIRMACION_AUTOMATICA', 'CUADRE_AUTOMATICO', 'VISTAS_USUARIO');
/* Proceso autónomo (07/11): el arribo automático y el retiro en CYBER vienen prendidos de fábrica;
   se dejan explícitos para que las pruebas no dependan de la semilla */
UPDATE cfg.PARAMETRO SET VALOR = '1' WHERE CLIENTE = '486' AND CLAVE IN ('ARRIBO_AUTOMATICO', 'RETIRO_CYBER_AUTOMATICO');
/* Controles de dic-2026: los archivos de prueba se acaban de generar (siempre "se están copiando") y el escenario usa bases
   de distintos tamaños; el archivo a medio copiar y el volumen contra la base anterior se prueban aparte (bloque CONTROLES) */
UPDATE cfg.PARAMETRO SET VALOR = '0' WHERE CLIENTE = '486' AND CLAVE IN ('ARCHIVO_MIN_ESTABLE', 'ASIG_MIN_PCT_BASE_ANTERIOR');
/* Validación de datos de la entrada: el escenario trae a propósito un saldo 'abc' y un correo sin arroba para probar
   el rechazo por renglón. Esas reglas se toleran aquí; la detención se prueba aparte. El riesgo repetido o vacío
   no tiene tolerancia: detiene la asignación (bloque LLAVE). */
UPDATE cfg.VALIDACION_DATO SET PCT_MAX = 100
WHERE CLIENTE = '486' AND ((CODIGO = 'MAESTRA_TDC' AND CAMPO = 'SDO_ACT' AND TIPO = 'IMPORTE')
                        OR (CODIGO = 'MAESTRA_CONSUMO' AND CAMPO = 'CORREO1' AND TIPO = 'CORREO'));
/* 20/11: el escenario vuelve a leer los mismos archivos en varias fechas y sus saldos traen a propósito un crédito que no
   está en el DAT; ARCHIVO_IGUAL y CRUCE_DAT se prueban aparte (bloque LLAVE POR RIESGO) */
UPDATE cfg.VALIDACION_DATO SET ACTIVO = 0 WHERE CLIENTE = '486' AND TIPO = 'ARCHIVO_IGUAL';
UPDATE cfg.VALIDACION_DATO SET PCT_MAX = 100 WHERE CLIENTE = '486' AND TIPO = 'CRUCE_DAT';
INSERT INTO cfg.EXCLUSION (CLIENTE, TIPO, VALOR, MOTIVO) VALUES ('486', 'CUENTA', '20000008', 'Prueba de exclusión');
INSERT INTO cfg.EXCLUSION (CLIENTE, TIPO, VALOR, VALOR2, MOTIVO) VALUES ('486', 'TELEFONO', '5533333333', '486-104', 'Prueba de queja (TELBAJ)');
INSERT INTO cfg.EXCLUSION (CLIENTE, TIPO, VALOR, VALOR2, MOTIVO) VALUES ('486', 'CORREO', 'malo@correo.com', '20000009', 'Prueba de EMAILMALO');
INSERT INTO cfg.PLAN_NUMERACION (LADA, SERIE, N_INI, N_FIN, TIPORED)
VALUES ('55', '1111', 0, 9999, 'MOVIL'), ('477', '123', 4000, 4999, 'MOVIL'), ('477', '123', 0, 3999, 'FIJO'), ('477', '700', 0, 9999, 'FIJO'),
       ('55', '9999', 0, 9999, 'FIJO'), ('55', '7777', 0, 9999, 'FIJO'), ('55', '4444', 0, 9999, 'FIJO');

INSERT INTO dat.DAT_486 (FOLIO, CLIENTE, SUB_CTE, NOMBRE1, CUENTA, CUENTA2, RIESGO, DES_PROD, SEGMENTO2, TIPO, SDO_ACT, SDO_VDO,
                         PAG_MIN, SALDO1, SALDO2, SALDO3, TEL1, ETIQUETA1, PVS, TRAMO, SEG, DIRECC1, DIRECC2, DIRECC3, DIRECC4, ESTADO,
                         FE_ASIG, FE_REC, FE_REG)
VALUES
('100', '486', 'NVA', 'CLIENTE PRUEBA UNO', '1000000001', '486-100', '1000000001', '1111XAXX010101000', 'TDC', 'TDC_VEN', 1000, 1100,
 150, 3000, 4500, 1500, '5511111111', 'MORA 1', '120', '45', 'VEN4', 'CALLE FICTICIA 1', 'Colonia Prueba', '06600', 'Ciudad Prueba', 'CDMX',
 '2026-10-01', '2026-10-01', '2026-10-31'),
('101', '486', 'NVA', 'CLIENTE PRUEBA DOS', '1000000002', '486-101', '1000000002', '2222XAXX010101000', 'TDC', 'TDC_VEN', 800, 800,
 100, 0, 0, 0, NULL, NULL, '90', '45', 'VEN4', NULL, NULL, NULL, NULL, NULL, '2026-10-01', '2026-10-01', '2026-10-31'),
('102', '486', 'NVA', 'CLIENTE PRUEBA C1', '20000001', '486-102', '20000001', '90000001-CRN-20000001', 'CONSUMO', 'PERS_VEN', 5000, 800,
 0, 900, 1200, 400, '5511111111', NULL, '96', '90+', NULL, 'CALLE FICTICIA 2', 'Colonia Prueba', '06600', 'Ciudad Prueba', 'CDMX',
 '2026-10-01', '2026-10-01', '2026-10-31'),
('103', '486', 'NVA', 'CLIENTE PRUEBA C2', '20000002', '486-103', '20000002', '90000002-CRN-20000002', 'CONSUMO', 'PERS_VEN', 600, 60,
 0, 0, 0, 0, NULL, NULL, '96', '90+', NULL, NULL, NULL, NULL, NULL, NULL, '2026-10-01', '2026-10-01', '2026-10-31'),
('104', '486', 'NVA', 'CLIENTE PRUEBA C3', '20000003', '486-104', '20000003', '90000003-CRN-20000003', 'CONSUMO', 'PERS_VEN', 3000, 300,
 0, 900, 1200, 400, '5533333333', NULL, '96', '90+', NULL, 'CALLE FICTICIA 2', 'Colonia Prueba', '06600', 'Ciudad Prueba', 'CDMX',
 '2026-10-01', '2026-10-01', '2026-10-31');

/* Teléfonos de prueba en TEL14..TEL16 (no se tocan al actualizar existentes) */
/* 09/12: la llave única es RIESGO; CUENTA y CTA_BANCO, la cuenta creada que va a CYBER (en TDC la armada) */
UPDATE dat.DAT_486 SET CTA_BANCO = CASE WHEN SEGMENTO2 = 'TDC' THEN DES_PROD ELSE CUENTA END;
UPDATE dat.DAT_486 SET CUENTA = LEFT(CTA_BANCO, 20);
UPDATE dat.DAT_486 SET TEL14 = '4771234567', TEL15 = '477-700-1234', TEL16 = '4777140350' WHERE RIESGO = '1000000001';
UPDATE dat.DAT_486 SET TEL14 = '55-4444-5555', TEL15 = '044 551111 1111', TEL16 = '12345' WHERE RIESGO = '20000003';

INSERT INTO dat.HISTORIA_FOLIO (CLIENTE, CUENTA, FOLIO, CUENTA2, SEGMENTO2, SUB_CTE, ESTATUS, FE_ALTA, FE_BAJA)
VALUES ('486', '1000000001', 100, '486-100', 'TDC', 'NVA', 'A', '2026-10-01', NULL),
       ('486', '1000000002', 101, '486-101', 'TDC', 'NVA', 'A', '2026-10-01', NULL),
       ('486', '20000001', 102, '486-102', 'CONSUMO', 'NVA', 'A', '2026-10-01', NULL),
       ('486', '20000002', 103, '486-103', 'CONSUMO', 'NVA', 'A', '2026-10-01', NULL),
       ('486', '20000003', 104, '486-104', 'CONSUMO', 'NVA', 'A', '2026-10-01', NULL),
       ('486', '20000009', 500, '486-500', 'CONSUMO', 'NVA', 'B', '2025-01-10', '2025-06-30');
GO

/* ---------------------------------------------------------------------
   Funciones
   --------------------------------------------------------------------- */
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT x.p, CASE WHEN x.e = x.o OR (x.e IS NULL AND x.o IS NULL) THEN 1 ELSE 0 END, CONCAT(N'esperado=[', x.e, N'] obtenido=[', x.o, N']')
FROM (SELECT N'fn_importe con $ y miles' AS p, CAST(N'1234.50' AS NVARCHAR(4000)) AS e, CAST(CONVERT(NVARCHAR(30), cfg.fn_importe(N'$1,234.50')) AS NVARCHAR(4000)) AS o) x;
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT x.p, CASE WHEN x.e = x.o OR (x.e IS NULL AND x.o IS NULL) THEN 1 ELSE 0 END, CONCAT(N'esperado=[', x.e, N'] obtenido=[', x.o, N']')
FROM (SELECT N'fn_importe cero contable de Excel' AS p, CAST(N'0.00' AS NVARCHAR(4000)) AS e, CAST(CONVERT(NVARCHAR(30), cfg.fn_importe(N' -   ')) AS NVARCHAR(4000)) AS o) x;
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT x.p, CASE WHEN x.e = x.o OR (x.e IS NULL AND x.o IS NULL) THEN 1 ELSE 0 END, CONCAT(N'esperado=[', x.e, N'] obtenido=[', x.o, N']')
FROM (SELECT N'fn_importe con espacios' AS p, CAST(N'12345.67' AS NVARCHAR(4000)) AS e, CAST(CONVERT(NVARCHAR(30), cfg.fn_importe(N' 12,345.67 ')) AS NVARCHAR(4000)) AS o) x;
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT x.p, CASE WHEN x.e = x.o OR (x.e IS NULL AND x.o IS NULL) THEN 1 ELSE 0 END, CONCAT(N'esperado=[', x.e, N'] obtenido=[', x.o, N']')
FROM (SELECT N'fn_importe inválido -> NULL' AS p, CAST(NULL AS NVARCHAR(4000)) AS e, CAST(CONVERT(NVARCHAR(30), cfg.fn_importe(N'abc')) AS NVARCHAR(4000)) AS o) x;
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT x.p, CASE WHEN x.e = x.o OR (x.e IS NULL AND x.o IS NULL) THEN 1 ELSE 0 END, CONCAT(N'esperado=[', x.e, N'] obtenido=[', x.o, N']')
FROM (SELECT N'fn_fecha AAAA-MM-DD con hora' AS p, CAST(N'2026-10-25' AS NVARCHAR(4000)) AS e, CAST(CONVERT(NVARCHAR(10), cfg.fn_fecha(N'2026-10-25 00:00:00.0', 'AAAA-MM-DD'), 23) AS NVARCHAR(4000)) AS o) x;
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT x.p, CASE WHEN x.e = x.o OR (x.e IS NULL AND x.o IS NULL) THEN 1 ELSE 0 END, CONCAT(N'esperado=[', x.e, N'] obtenido=[', x.o, N']')
FROM (SELECT N'fn_fecha AAAAMMDD' AS p, CAST(N'2026-11-02' AS NVARCHAR(4000)) AS e, CAST(CONVERT(NVARCHAR(10), cfg.fn_fecha(N'20261102', 'AAAAMMDD'), 23) AS NVARCHAR(4000)) AS o) x;
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT x.p, CASE WHEN x.e = x.o OR (x.e IS NULL AND x.o IS NULL) THEN 1 ELSE 0 END, CONCAT(N'esperado=[', x.e, N'] obtenido=[', x.o, N']')
FROM (SELECT N'fn_pad_importe legado (negativo sale positivo)' AS p, CAST(N'000000000012.50' AS NVARCHAR(4000)) AS e, CAST(cfg.fn_pad_importe(-12.50, 15, 'ABS_LEGADO') AS NVARCHAR(4000)) AS o) x;
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT x.p, CASE WHEN x.e = x.o OR (x.e IS NULL AND x.o IS NULL) THEN 1 ELSE 0 END, CONCAT(N'esperado=[', x.e, N'] obtenido=[', x.o, N']')
FROM (SELECT N'fn_pad_importe con signo' AS p, CAST(N'-00000000012.50' AS NVARCHAR(4000)) AS e, CAST(cfg.fn_pad_importe(-12.50, 15, 'SIGNO') AS NVARCHAR(4000)) AS o) x;
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT x.p, CASE WHEN x.e = x.o THEN 1 ELSE 0 END, CONCAT(N'esperado=[', x.e, N'] obtenido=[', x.o, N']')
FROM (SELECT N'Negativos en cero (decisión 30/10: el saldo <= 0 se retira)' AS p, CAST(N'CERO|000000000000.00|000000000012.50' AS NVARCHAR(4000)) AS e,
             CAST(CONCAT(cfg.fn_param('486', 'NEGATIVO_MODO'), '|', cfg.fn_pad_importe(-12.50, 15, cfg.fn_param('486', 'NEGATIVO_MODO')), '|',
                         cfg.fn_pad_importe(12.50, 15, cfg.fn_param('486', 'NEGATIVO_MODO'))) AS NVARCHAR(4000)) AS o) x;
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT x.p, CASE WHEN x.e = x.o OR (x.e IS NULL AND x.o IS NULL) THEN 1 ELSE 0 END, CONCAT(N'esperado=[', x.e, N'] obtenido=[', x.o, N']')
FROM (SELECT N'fn_cp_estado' AS p, CAST(N'GTO' AS NVARCHAR(4000)) AS e, CAST(cfg.fn_cp_estado('37236') AS NVARCHAR(4000)) AS o) x;
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT x.p, CASE WHEN x.e = x.o THEN 1 ELSE 0 END, CONCAT(N'esperado=[', x.e, N'] obtenido=[', x.o, N']')
FROM (SELECT N'fn_ruta: carpeta del día con mes en español' AS p, N'Q:\CYBER\C_486\2026\octubre\28\|Q:\CYBER\C_486\2027\enero\05\' AS e,
             CONCAT((SELECT RUTA FROM (SELECT DISTINCT cfg.fn_ruta(N'Q:\CYBER\C_486\{AAAA}\{MES}\{DD}\', '2026-10-28') AS RUTA) r), '|',
                    cfg.fn_ruta(N'Q:\CYBER\C_486\{AAAA}\{MES}\{DD}\', '2027-01-05')) AS o) x;
GO

/* Flujo diario: día hábil anterior, fin de semana, archivos presentes y candado ACT -> ASIG */
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT x.p, CASE WHEN x.e = x.o THEN 1 ELSE 0 END, CONCAT(N'esperado=[', x.e, N'] obtenido=[', x.o, N']')
FROM (SELECT N'fn_dia_habil_anterior (lunes -> viernes) y fin de semana' AS p, N'2026-10-30|2026-11-02|2026-11-06|1|0' AS e,
             CONCAT(CONVERT(CHAR(10), cfg.fn_dia_habil_anterior('2026-11-02'), 23), '|', CONVERT(CHAR(10), cfg.fn_dia_habil_anterior('2026-11-03'), 23), '|',
                    CONVERT(CHAR(10), cfg.fn_dia_habil_anterior('2026-11-08'), 23), '|', cfg.fn_es_fin_de_semana('2026-11-07'), '|', cfg.fn_es_fin_de_semana('2026-11-06')) AS o) x;
DECLARE @na INT, @ns INT;
EXEC ops.sp_archivos_presentes '486', 'ACT', '2026-11-03', @na OUTPUT;
EXEC ops.sp_archivos_presentes '486', 'ASIG', '2026-11-02', @ns OUTPUT;
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT N'Archivos presentes: 3 de actualización, 2 maestras', CASE WHEN @na = 3 AND @ns = 2 THEN 1 ELSE 0 END, CONCAT(@na, '|', @ns);
DECLARE @d TABLE (RESULTADO VARCHAR(60));
INSERT INTO @d EXEC ops.sp_diario_486 '2026-11-07';
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT N'Diario: fin de semana no corre', CASE WHEN (SELECT RESULTADO FROM @d) = 'FIN DE SEMANA' THEN 1 ELSE 0 END, (SELECT RESULTADO FROM @d);
UPDATE cfg.PARAMETRO SET VALOR = '1' WHERE CLIENTE = '486' AND CLAVE = 'ASIG_REQUIERE_ACT';
BEGIN TRY
    EXEC ops.sp_asignacion_486 @fecha = '2026-11-09';
    INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) VALUES (N'Candado: asignación sin actualización del día debe detenerse', 0, N'No se detuvo');
END TRY
BEGIN CATCH
    INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT N'Candado: asignación sin actualización del día se detiene (50110) sin abrir corrida',
           CASE WHEN ERROR_NUMBER() = 50110 AND NOT EXISTS (SELECT 1 FROM ops.CORRIDA) THEN 1 ELSE 0 END, ERROR_MESSAGE();
END CATCH;
UPDATE cfg.PARAMETRO SET VALOR = '0' WHERE CLIENTE = '486' AND CLAVE = 'ASIG_REQUIERE_ACT';
GO

/* ---------------------------------------------------------------------
   Correo dinámico
   --------------------------------------------------------------------- */
DECLARE @r TABLE (PARA NVARCHAR(MAX), CC NVARCHAR(MAX), CCO NVARCHAR(MAX), ASUNTO NVARCHAR(255), CUERPO_HTML NVARCHAR(MAX), ADJUNTOS NVARCHAR(MAX));
INSERT INTO @r EXEC mail.sp_enviar @plantilla = 'CONFIRMACION_ASIG_486', @valores = N'{"RESUMEN":"Archivos: 2"}', @solo_prueba = 1;
DECLARE @para NVARCHAR(MAX), @cco NVARCHAR(MAX), @cuerpo NVARCHAR(MAX);
SELECT @para = PARA, @cco = CCO, @cuerpo = CUERPO_HTML FROM @r;
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT N'Correo: TO armado desde la tabla', ISNULL(CASE WHEN @para LIKE N'%erika.ramos@sertec.com.mx%' THEN 1 ELSE 0 END, 0), CAST(@para AS NVARCHAR(4000));
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT N'Correo: BCC armado desde la tabla', ISNULL(CASE WHEN @cco LIKE N'%asig.cdmx@sertec.com.mx%' THEN 1 ELSE 0 END, 0), CAST(@cco AS NVARCHAR(4000));
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT N'Correo: firma y aviso insertados', ISNULL(CASE WHEN @cuerpo NOT LIKE N'%{{%' AND @cuerpo LIKE N'%SERTEC%' THEN 1 ELSE 0 END, 0), CAST(LEFT(@cuerpo, 300) AS NVARCHAR(4000));
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT N'Correo: diseño del 26/11 (encabezado morado BanBajío, título, firma con el buzón del 486, sin Book Antiqua)',
       ISNULL(CASE WHEN @cuerpo LIKE N'%background-color:#583b95%' AND @cuerpo LIKE N'%Asignación realizada%'
                    AND @cuerpo LIKE N'%mailto:asig.486.cdmx@sertec.com.mx%' AND @cuerpo NOT LIKE N'%Book Antiqua%'
                    AND @cuerpo LIKE N'%CONFIDENCIALIDAD%' THEN 1 ELSE 0 END, 0), CAST(LEFT(@cuerpo, 300) AS NVARCHAR(4000));

EXEC mail.sp_destinatario_alta 'OPERACION_ASIG_486', 'Nuevo.Correo@Sertec.com.mx', 'CC';
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT x.p, CASE WHEN x.e = x.o OR (x.e IS NULL AND x.o IS NULL) THEN 1 ELSE 0 END, CONCAT(N'esperado=[', x.e, N'] obtenido=[', x.o, N']')
FROM (SELECT N'Correo: alta de destinatario' AS p, CAST(N'nuevo.correo@sertec.com.mx' AS NVARCHAR(4000)) AS e, CAST((SELECT CC FROM mail.v_LISTA_RESUELTA WHERE LISTA = 'OPERACION_ASIG_486') AS NVARCHAR(4000)) AS o) x;
EXEC mail.sp_destinatario_baja 'OPERACION_ASIG_486', 'nuevo.correo@sertec.com.mx';
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT x.p, CASE WHEN x.e = x.o OR (x.e IS NULL AND x.o IS NULL) THEN 1 ELSE 0 END, CONCAT(N'esperado=[', x.e, N'] obtenido=[', x.o, N']')
FROM (SELECT N'Correo: baja de destinatario' AS p, CAST(NULL AS NVARCHAR(4000)) AS e, CAST((SELECT CC FROM mail.v_LISTA_RESUELTA WHERE LISTA = 'OPERACION_ASIG_486') AS NVARCHAR(4000)) AS o) x;
GO

/* ---------------------------------------------------------------------
   ASIGNACIÓN 1: la devolución supera el tope -> se cancela
   --------------------------------------------------------------------- */
UPDATE cfg.PARAMETRO SET VALOR = '10' WHERE CLIENTE = '486' AND CLAVE = 'TOPE_DEVOLUCION_PCT';
DECLARE @id INT;
BEGIN TRY
    EXEC ops.sp_asignacion_486 @fecha = '2026-11-02', @hora_llegada = '09:15', @id_corrida = @id OUTPUT;
    INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT N'Asignación con devolución masiva debe detenerse', ISNULL(0, 0), CAST(N'No se detuvo' AS NVARCHAR(4000));
END TRY
BEGIN CATCH
    INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT x.p, CASE WHEN x.e = x.o OR (x.e IS NULL AND x.o IS NULL) THEN 1 ELSE 0 END, CONCAT(N'esperado=[', x.e, N'] obtenido=[', x.o, N']')
    FROM (SELECT N'Asignación con devolución masiva: error 50100' AS p, CAST(N'50100' AS NVARCHAR(4000)) AS e, CAST(CAST(ERROR_NUMBER() AS NVARCHAR(10)) AS NVARCHAR(4000)) AS o) x;
END CATCH;
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT x.p, CASE WHEN x.e = x.o OR (x.e IS NULL AND x.o IS NULL) THEN 1 ELSE 0 END, CONCAT(N'esperado=[', x.e, N'] obtenido=[', x.o, N']')
FROM (SELECT N'Asignación cancelada: estatus de la corrida' AS p, CAST(N'CANCELADA' AS NVARCHAR(4000)) AS e, CAST((SELECT TOP (1) ESTATUS FROM ops.CORRIDA WHERE PROCESO = 'ASIG' ORDER BY ID_CORRIDA DESC) AS NVARCHAR(4000)) AS o) x;
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT x.p, CASE WHEN x.e = x.o OR (x.e IS NULL AND x.o IS NULL) THEN 1 ELSE 0 END, CONCAT(N'esperado=[', x.e, N'] obtenido=[', x.o, N']')
FROM (SELECT N'Asignación cancelada: el DAT no cambió' AS p, CAST(N'5' AS NVARCHAR(4000)) AS e, CAST((SELECT CAST(COUNT(*) AS NVARCHAR(10)) FROM dat.DAT_486) AS NVARCHAR(4000)) AS o) x;
DECLARE @c1 INT = (SELECT TOP (1) ID_CORRIDA FROM ops.CORRIDA WHERE PROCESO = 'ASIG' ORDER BY ID_CORRIDA DESC);
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT x.p, CASE WHEN x.e = x.o THEN 1 ELSE 0 END, CONCAT(N'esperado=[', x.e, N'] obtenido=[', x.o, N']')
FROM (SELECT N'Retroceso automático: la corrida cancelada conserva su estatus y no deja base maestra' AS p, N'CANCELADA|1|1|0' AS e,
             CONCAT((SELECT ESTATUS FROM ops.CORRIDA WHERE ID_CORRIDA = @c1), '|',
                    (SELECT CAST(REVERTIDA_AUTO AS INT) FROM ops.CORRIDA WHERE ID_CORRIDA = @c1), '|',
                    (SELECT COUNT(*) FROM ops.BITACORA WHERE ID_CORRIDA = @c1 AND PASO = 'RETROCESO' AND ESTATUS = 'OK'), '|',
                    (SELECT COUNT(*) FROM dat.BASE_RECIBIDA_ARCHIVO WHERE ID_CORRIDA = @c1)) AS o) x;
/* Una base anterior de TDC (ficticia) para probar que el retroceso la devuelve a vigente */
INSERT INTO dat.BASE_RECIBIDA_ARCHIVO (ID_CORRIDA, CODIGO, CLIENTE, ARCHIVO, ENCABEZADOS, REGISTROS, VIGENTE)
VALUES (0, 'MAESTRA_TDC', '486', N'BASE MAESTRA_TARJETA anterior.csv', N'[]', 0, 1);
GO

/* ---------------------------------------------------------------------
   ASIGNACIÓN 2: sin tope, aplicando el retiro
   --------------------------------------------------------------------- */
UPDATE cfg.PARAMETRO SET VALOR = '' WHERE CLIENTE = '486' AND CLAVE = 'TOPE_DEVOLUCION_PCT';   -- la base se trabaja como llega
DECLARE @id INT;
BEGIN TRY
    EXEC ops.sp_asignacion_486 @fecha = '2026-11-02', @hora_llegada = '09:15', @aplicar_retiro = 1,
         @id_corrida = @id OUTPUT;
    INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT N'Asignación termina OK', ISNULL(1, 0), CAST(NULL AS NVARCHAR(4000));
END TRY
BEGIN CATCH
    INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT N'Asignación termina OK', ISNULL(0, 0), CAST(ERROR_MESSAGE() AS NVARCHAR(4000));
    PRINT CONCAT(N'FALLA asignación: ', ERROR_NUMBER(), N' ', ERROR_PROCEDURE(), N' línea ', ERROR_LINE(), N': ', ERROR_MESSAGE());
END CATCH;
SET @id = (SELECT MAX(ID_CORRIDA) FROM ops.CORRIDA WHERE PROCESO = 'ASIG');

INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT x.p, CASE WHEN x.e = x.o OR (x.e IS NULL AND x.o IS NULL) THEN 1 ELSE 0 END, CONCAT(N'esperado=[', x.e, N'] obtenido=[', x.o, N']')
FROM (SELECT N'ASIG: archivos cargados' AS p, CAST(N'2' AS NVARCHAR(4000)) AS e, CAST((SELECT CAST(COUNT(*) AS NVARCHAR(10)) FROM ops.ARCHIVO_CARGADO WHERE ID_CORRIDA = @id AND ESTATUS = 'CARGADO') AS NVARCHAR(4000)) AS o) x;
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT N'ASIG: rechazo por saldo inválido (abc)', ISNULL(CASE WHEN EXISTS (SELECT 1 FROM ops.RECHAZO WHERE ID_CORRIDA = @id AND ORIGEN = 'MAESTRA_TDC' AND MOTIVO LIKE N'%SDO_ACT%') THEN 1 ELSE 0 END, 0), CAST(NULL AS NVARCHAR(4000));
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT N'ASIG: cuenta excluida (exc486)', ISNULL(CASE WHEN EXISTS (SELECT 1 FROM ops.RECHAZO WHERE ID_CORRIDA = @id AND ORIGEN = 'EXCLUSION_CUENTAS')
           AND NOT EXISTS (SELECT 1 FROM dat.DAT_486 WHERE RIESGO = '20000008') THEN 1 ELSE 0 END, 0), CAST(NULL AS NVARCHAR(4000));
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT N'ASIG: alerta por saldo <= 0 en Consumo', ISNULL(CASE WHEN EXISTS (SELECT 1 FROM ops.BITACORA WHERE ID_CORRIDA = @id AND PASO = 'SDO_ACT_CONSUMO_CERO') THEN 1 ELSE 0 END, 0), CAST(NULL AS NVARCHAR(4000));
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT x.p, CASE WHEN x.e = x.o OR (x.e IS NULL AND x.o IS NULL) THEN 1 ELSE 0 END, CONCAT(N'esperado=[', x.e, N'] obtenido=[', x.o, N']')
FROM (SELECT N'ASIG: devoluciones por segmento (C2 y T2)' AS p, CAST(N'1000000002,20000002' AS NVARCHAR(4000)) AS e, CAST((SELECT STRING_AGG(CUENTA, ',') WITHIN GROUP (ORDER BY CUENTA) FROM ops.DEVOLUCION WHERE ID_CORRIDA = @id) AS NVARCHAR(4000)) AS o) x;
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT x.p, CASE WHEN x.e = x.o OR (x.e IS NULL AND x.o IS NULL) THEN 1 ELSE 0 END, CONCAT(N'esperado=[', x.e, N'] obtenido=[', x.o, N']')
FROM (SELECT N'ASIG: DAT final (3 existentes + 4 NVA + 1 REA)' AS p, CAST(N'8' AS NVARCHAR(4000)) AS e, CAST((SELECT CAST(COUNT(*) AS NVARCHAR(10)) FROM dat.DAT_486) AS NVARCHAR(4000)) AS o) x;
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT x.p, CASE WHEN x.e = x.o OR (x.e IS NULL AND x.o IS NULL) THEN 1 ELSE 0 END, CONCAT(N'esperado=[', x.e, N'] obtenido=[', x.o, N']')
FROM (SELECT N'ASIG: folios NVA consecutivos' AS p, CAST(N'20000004:100001,20000005:100002,1000000003:100003,1000000004:100004' AS NVARCHAR(4000)) AS e, CAST((SELECT STRING_AGG(CONCAT(RIESGO, ':', FOLIO), ',') WITHIN GROUP (ORDER BY FOLIO) FROM dat.DAT_486 WHERE SUB_CTE = 'NVA' AND ID_CORRIDA_ALTA = @id) AS NVARCHAR(4000)) AS o) x;
DECLARE @rs_llave NVARCHAR(4000);
/* La cuenta TDC nueva queda con llave = riesgo y la armada en CTA_BANCO (que es lo que va a CYBER) */
SET @rs_llave = CONCAT((SELECT TOP (1) CONCAT(CUENTA, ':', CTA_BANCO, ':', RIESGO) FROM dat.HISTORIA_FOLIO WHERE CUENTA2 = '486-100003' AND ID_CORRIDA_ALTA = @id ORDER BY ID DESC), '|',
                 CASE WHEN EXISTS (SELECT 1 FROM ops.SALIDA_LINEA WHERE ID_CORRIDA = @id AND ARCHIVO = 'SCBSDOS' AND LINEA LIKE N'%3333XAXX010101000%') THEN 'SI' ELSE 'NO' END, '|',
                 CASE WHEN EXISTS (SELECT 1 FROM ops.SALIDA_LINEA WHERE ID_CORRIDA = @id AND ARCHIVO = 'SCBSDOS' AND LINEA LIKE N'%486-100003%1000000003%') THEN 'SI' ELSE 'NO' END);
EXEC pru.sp_igual N'LLAVE: TDC nueva con llave = ACC_NUM y la cuenta armada en CTA_BANCO; en el SCBSDOS va la armada (DMSSNUM) y el riesgo',
     N'1000000003:3333XAXX010101000:1000000003|SI|SI', @rs_llave;
/* En el DAT: CUENTA = la cuenta creada (en TDC la armada), RIESGO = la llave única; en Consumo las tres son el crédito */
SET @rs_llave = CONCAT((SELECT CONCAT(CUENTA, ':', CTA_BANCO, ':', RIESGO) FROM dat.DAT_486 WHERE CUENTA2 = '486-100003'), '|',
                       (SELECT CONCAT(CUENTA, ':', CTA_BANCO, ':', RIESGO) FROM dat.DAT_486 WHERE RIESGO = '20000004'), '|',
                       (SELECT COUNT(*) FROM sys.indexes i JOIN sys.index_columns ic ON ic.object_id = i.object_id AND ic.index_id = i.index_id
                        JOIN sys.columns c ON c.object_id = ic.object_id AND c.column_id = ic.column_id
                        WHERE i.object_id = OBJECT_ID('dat.DAT_486') AND i.is_primary_key = 1 AND c.name = 'RIESGO'));
EXEC pru.sp_igual N'LLAVE: en el DAT la columna CUENTA muestra la cuenta creada y la llave primaria es RIESGO',
     N'3333XAXX010101000:3333XAXX010101000:1000000003|20000004:20000004:20000004|1', @rs_llave;

INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT x.p, CASE WHEN x.e = x.o THEN 1 ELSE 0 END, CONCAT(N'esperado=[', x.e, N'] obtenido=[', x.o, N']')
FROM (SELECT N'ASIG: base maestra vigente y anterior por segmento' AS p, N'0|1' AS e,
             CONCAT((SELECT CAST(VIGENTE AS INT) FROM dat.BASE_RECIBIDA_ARCHIVO WHERE ID_CORRIDA = 0 AND CODIGO = 'MAESTRA_TDC'), '|',
                    (SELECT CAST(VIGENTE AS INT) FROM dat.BASE_RECIBIDA_ARCHIVO WHERE ID_CORRIDA = @id AND CODIGO = 'MAESTRA_TDC')) AS o) x;
/* El último renglón por cuenta se guarda después de la homologación: también Consumo (RIESGO = CUENTA, derivado) */
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT x.p, CASE WHEN x.e = x.o THEN 1 ELSE 0 END, CONCAT(N'esperado=[', x.e, N'] obtenido=[', x.o, N']')
FROM (SELECT N'ASIG: último renglón de la base maestra por cuenta guardado para TDC (ACC_NUM) y Consumo (CUENTA)' AS p, N'1000000001|20000001' AS e,
             CONCAT((SELECT LLAVE FROM dat.BASE_MAESTRA_CUENTA WHERE CLIENTE = '486' AND CODIGO = 'MAESTRA_TDC' AND ID_CORRIDA = @id AND LLAVE = '1000000001'), '|',
                    (SELECT LLAVE FROM dat.BASE_MAESTRA_CUENTA WHERE CLIENTE = '486' AND CODIGO = 'MAESTRA_CONSUMO' AND ID_CORRIDA = @id AND LLAVE = '20000001')) AS o) x;
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT x.p, CASE WHEN x.e = x.o OR (x.e IS NULL AND x.o IS NULL) THEN 1 ELSE 0 END, CONCAT(N'esperado=[', x.e, N'] obtenido=[', x.o, N']')
FROM (SELECT N'ASIG: consecutivo actualizado' AS p, CAST(N'100004' AS NVARCHAR(4000)) AS e, CAST((SELECT CAST(ULTIMO_FOLIO AS NVARCHAR(10)) FROM dat.FOLIO_CONSECUTIVO WHERE CLIENTE = '486') AS NVARCHAR(4000)) AS o) x;

/* Primera asignación del mes: las existentes que llegaron en la base quedan con fecha de recepción y asignación del día */
DECLARE @rs_fm NVARCHAR(4000) = CONCAT(
    (SELECT STRING_AGG(CONCAT(RIESGO, ':', CONVERT(CHAR(8), FE_REC, 112), ':', CONVERT(CHAR(8), FE_ASIG, 112), ':', CONVERT(CHAR(8), FE_REG, 112)), ',') WITHIN GROUP (ORDER BY RIESGO)
     FROM dat.DAT_486 WHERE RIESGO IN ('1000000001', '20000001')), '|',
    (SELECT COUNT(*) FROM ops.BITACORA WHERE ID_CORRIDA = @id AND PASO = 'ASIG FECHAS MES' AND MENSAJE LIKE N'%CONSUMO%TDC%'));
EXEC pru.sp_igual N'ASIG: primera asignación del mes pone FE_REC y FE_ASIG del día a las existentes de la base (FE_REG + 30)',
     N'1000000001:20261102:20261102:20261202,20000001:20261102:20261102:20261202|1', @rs_fm;
/* Otra asignación de TDC el mismo mes no las toca; la primera del mes siguiente sí */
DECLARE @fm INT;
DECLARE @fm_ant TABLE (FE_ASIG DATE, FE_REC DATE, FE_REG DATE, ULT INT, TRAMO VARCHAR(20));
INSERT INTO @fm_ant SELECT FE_ASIG, FE_REC, FE_REG, ID_CORRIDA_ULT, TRAMO FROM dat.DAT_486 WHERE RIESGO = '1000000001';
UPDATE dat.DAT_486 SET TRAMO = '60-89' WHERE RIESGO = '1000000001';
UPDATE dat.DAT_486 SET FE_REC = '2026-10-01', FE_ASIG = '2026-10-01' WHERE RIESGO = '1000000001';
EXEC ops.sp_corrida_iniciar '486', 'ASIG', '2026-11-20', NULL, @fm OUTPUT;
INSERT INTO stg.LAYOUT_486 SELECT d.*, @fm, 'MAESTRA_TDC', 0, NULL FROM dat.DAT_486 d WHERE d.RIESGO = '1000000001';   -- igual al DAT, salvo el tramo
UPDATE stg.LAYOUT_486 SET TRAMO = '90+' WHERE ID_CORRIDA = @fm;   -- la base nueva trae otro tramo: no debe cambiar (SEG_CICLO, correo del 29/12)
EXEC ops.sp_asig_existentes @fm;
SET @rs_fm = (SELECT CONCAT(CONVERT(CHAR(8), FE_REC, 112), ':', TRAMO) FROM dat.DAT_486 WHERE RIESGO = '1000000001');
UPDATE ops.CORRIDA SET FECHA_PROCESO = '2026-12-01' WHERE ID_CORRIDA = @fm;
EXEC ops.sp_asig_existentes @fm;
SET @rs_fm = CONCAT(@rs_fm, '|', (SELECT CONCAT(CONVERT(CHAR(8), FE_REC, 112), ':', TRAMO) FROM dat.DAT_486 WHERE RIESGO = '1000000001'));
DELETE FROM stg.LAYOUT_486 WHERE ID_CORRIDA = @fm;
/* La corrida de prueba no debe quedar como corrida posterior (retroceso, correos): se borra */
DELETE FROM ops.BITACORA WHERE ID_CORRIDA = @fm;
DELETE FROM ops.ETIQUETA6_BLANQUEO WHERE ID_CORRIDA = @fm;
DELETE FROM ops.CORRIDA WHERE ID_CORRIDA = @fm;
/* Las pruebas siguientes usan IDs de corrida fijos: se devuelve el identity al valor previo */
DECLARE @fm_reseed INT = @fm - 1;
DBCC CHECKIDENT ('ops.CORRIDA', RESEED, @fm_reseed) WITH NO_INFOMSGS;
UPDATE d SET FE_ASIG = a.FE_ASIG, FE_REC = a.FE_REC, FE_REG = a.FE_REG, ID_CORRIDA_ULT = a.ULT, TRAMO = a.TRAMO FROM dat.DAT_486 d CROSS JOIN @fm_ant a WHERE d.RIESGO = '1000000001';
EXEC pru.sp_igual N'ASIG: segunda asignación del mes conserva las fechas; la primera del mes siguiente las refresca; TRAMO (SEG_CICLO) no cambia nunca', N'20261001:60-89|20261201:60-89', @rs_fm;
/* Cada base maestra lleva su propio "primero de mes": TDC ya tuvo su primera asignación de diciembre
   y Consumo no; una asignación con ambas solo refresca las fechas de Consumo */
DECLARE @sg1 INT, @sg2 INT, @rs_sg NVARCHAR(200);
DECLARE @sg_ant TABLE (CUENTA VARCHAR(30), FE_ASIG DATE, FE_REC DATE, FE_REG DATE, ULT INT);
INSERT INTO @sg_ant SELECT RIESGO, FE_ASIG, FE_REC, FE_REG, ID_CORRIDA_ULT FROM dat.DAT_486 WHERE RIESGO IN ('1000000001', '20000001');
UPDATE dat.DAT_486 SET FE_REC = '2026-10-01', FE_ASIG = '2026-10-01' WHERE RIESGO IN ('1000000001', '20000001');
EXEC ops.sp_corrida_iniciar '486', 'ASIG', '2026-12-01', NULL, @sg1 OUTPUT;   -- primera de TDC en diciembre (solo trajo TDC)
INSERT INTO ops.ARCHIVO_CARGADO (ID_CORRIDA, ID_ARCHIVO, ESTATUS)
SELECT @sg1, ID_ARCHIVO, 'CARGADO' FROM cfg.ARCHIVO WHERE CLIENTE = '486' AND PROCESO = 'ASIG' AND CODIGO = 'MAESTRA_TDC';
UPDATE ops.CORRIDA SET ESTATUS = 'OK' WHERE ID_CORRIDA = @sg1;
EXEC ops.sp_corrida_iniciar '486', 'ASIG', '2026-12-03', NULL, @sg2 OUTPUT;   -- llega Consumo por primera vez y otra vez TDC
INSERT INTO stg.LAYOUT_486 SELECT d.*, @sg2, IIF(d.SEGMENTO2 = 'TDC', 'MAESTRA_TDC', 'MAESTRA_CONSUMO'), 0, NULL FROM dat.DAT_486 d WHERE d.RIESGO IN ('1000000001', '20000001');
EXEC ops.sp_asig_existentes @sg2;
SET @rs_sg = (SELECT STRING_AGG(CONCAT(SEGMENTO2, ':', CONVERT(CHAR(8), FE_REC, 112), ':', CONVERT(CHAR(8), FE_ASIG, 112)), ',') WITHIN GROUP (ORDER BY SEGMENTO2)
              FROM dat.DAT_486 WHERE RIESGO IN ('1000000001', '20000001'));
DELETE FROM stg.LAYOUT_486 WHERE ID_CORRIDA = @sg2;
DELETE FROM ops.ARCHIVO_CARGADO WHERE ID_CORRIDA IN (@sg1, @sg2);
DELETE FROM ops.BITACORA WHERE ID_CORRIDA IN (@sg1, @sg2);
DELETE FROM ops.ETIQUETA6_BLANQUEO WHERE ID_CORRIDA IN (@sg1, @sg2);
DELETE FROM ops.CORRIDA WHERE ID_CORRIDA IN (@sg1, @sg2);
DECLARE @sg_reseed INT = @sg1 - 1;
DBCC CHECKIDENT ('ops.CORRIDA', RESEED, @sg_reseed) WITH NO_INFOMSGS;
UPDATE d SET FE_ASIG = a.FE_ASIG, FE_REC = a.FE_REC, FE_REG = a.FE_REG, ID_CORRIDA_ULT = a.ULT FROM dat.DAT_486 d JOIN @sg_ant a ON a.CUENTA = d.RIESGO;
EXEC pru.sp_igual N'ASIG: el primero de mes es por base maestra (Consumo se refresca; TDC, que ya tuvo el suyo, no)',
     N'CONSUMO:20261203:20261203,TDC:20261001:20261001', @rs_sg;
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT x.p, CASE WHEN x.e = x.o OR (x.e IS NULL AND x.o IS NULL) THEN 1 ELSE 0 END, CONCAT(N'esperado=[', x.e, N'] obtenido=[', x.o, N']')
FROM (SELECT N'ASIG: REA reutiliza folio del histórico' AS p, CAST(N'REA|486-500' AS NVARCHAR(4000)) AS e, CAST((SELECT CONCAT(SUB_CTE, '|', CUENTA2) FROM dat.DAT_486 WHERE RIESGO = '20000009') AS NVARCHAR(4000)) AS o) x;
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT x.p, CASE WHEN x.e = x.o OR (x.e IS NULL AND x.o IS NULL) THEN 1 ELSE 0 END, CONCAT(N'esperado=[', x.e, N'] obtenido=[', x.o, N']')
FROM (SELECT N'ASIG: existente actualiza teléfono y etiqueta' AS p, CAST(N'5599999999|MORA 2' AS NVARCHAR(4000)) AS e, CAST((SELECT CONCAT(TEL1, '|', ETIQUETA1) FROM dat.DAT_486 WHERE RIESGO = '1000000001') AS NVARCHAR(4000)) AS o) x;
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT x.p, CASE WHEN x.e = x.o OR (x.e IS NULL AND x.o IS NULL) THEN 1 ELSE 0 END, CONCAT(N'esperado=[', x.e, N'] obtenido=[', x.o, N']')
FROM (SELECT N'ASIG: existente sin cambios solo recibe las fechas de la primera asignación del mes' AS p, CAST(N'20261102' AS NVARCHAR(4000)) AS e, CAST((SELECT CONVERT(CHAR(8), FE_REC, 112) FROM dat.DAT_486 WHERE RIESGO = '20000003' AND ID_CORRIDA_ULT = @id) AS NVARCHAR(4000)) AS o) x;
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT x.p, CASE WHEN x.e = x.o OR (x.e IS NULL AND x.o IS NULL) THEN 1 ELSE 0 END, CONCAT(N'esperado=[', x.e, N'] obtenido=[', x.o, N']')
FROM (SELECT N'ASIG: TDC saldo <= 0 toma SDO_VDO y TIPO por tramo' AS p, CAST(N'750.00|TDC_VEN' AS NVARCHAR(4000)) AS e, CAST((SELECT CONCAT(SDO_ACT, '|', TIPO) FROM dat.DAT_486 WHERE RIESGO = '1000000003') AS NVARCHAR(4000)) AS o) x;
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT x.p, CASE WHEN x.e = x.o OR (x.e IS NULL AND x.o IS NULL) THEN 1 ELSE 0 END, CONCAT(N'esperado=[', x.e, N'] obtenido=[', x.o, N']')
FROM (SELECT N'ASIG: TDC castigada y NAME2 "-" toma NAME1 (macro)' AS p, CAST(N'TDC_CAS|CLIENTE PRUEBA CUATRO' AS NVARCHAR(4000)) AS e, CAST((SELECT CONCAT(TIPO, '|', NOMBRE1) FROM dat.DAT_486 WHERE RIESGO = '1000000004') AS NVARCHAR(4000)) AS o) x;
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT x.p, CASE WHEN x.e = x.o OR (x.e IS NULL AND x.o IS NULL) THEN 1 ELSE 0 END, CONCAT(N'esperado=[', x.e, N'] obtenido=[', x.o, N']')
FROM (SELECT N'ASIG: Consumo importe con $, CP de 4 dígitos, homologación' AS p, CAST(N'1234.50|06600|NOMINA|NOMINA_VIG|400.00' AS NVARCHAR(4000)) AS e, CAST((SELECT CONCAT(SDO_ACT, '|', DIRECC3, '|', ESTRA3, '|', TIPO, '|', SALDO3) FROM dat.DAT_486 WHERE RIESGO = '20000004') AS NVARCHAR(4000)) AS o) x;
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT x.p, CASE WHEN x.e = x.o OR (x.e IS NULL AND x.o IS NULL) THEN 1 ELSE 0 END, CONCAT(N'esperado=[', x.e, N'] obtenido=[', x.o, N']')
FROM (SELECT N'ASIG: histórico de bajas (retiro)' AS p, CAST(N'2' AS NVARCHAR(4000)) AS e, CAST((SELECT CAST(COUNT(*) AS NVARCHAR(10)) FROM dat.HISTORIA_FOLIO WHERE ID_CORRIDA_BAJA = @id AND ESTATUS = 'B' AND DATOS_BAJA IS NOT NULL) AS NVARCHAR(4000)) AS o) x;
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT x.p, CASE WHEN x.e = x.o THEN 1 ELSE 0 END, CONCAT(N'esperado=[', x.e, N'] obtenido=[', x.o, N']')
FROM (SELECT N'ASIG: ya no se genera la devolución para Cyber_00 (AEM la toma de AEM.RETIROS_HOY)' AS p, N'0' AS e,
             CAST((SELECT COUNT(*) FROM ops.SALIDA_LINEA WHERE ID_CORRIDA = @id AND ARCHIVO = 'DEVOL_CYBER') AS NVARCHAR(10)) AS o) x;
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT x.p, CASE WHEN x.e = x.o OR (x.e IS NULL AND x.o IS NULL) THEN 1 ELSE 0 END, CONCAT(N'esperado=[', x.e, N'] obtenido=[', x.o, N']')
FROM (SELECT N'ASIG: script de retiro para CYBER' AS p, CAST(N'update RCVRY.delqmst set dmstatus=''R'' where dmacctg=''1'' and dmacct=''486-101'';' AS NVARCHAR(4000)) AS e, CAST((SELECT SENTENCIA FROM ops.CYBER_SCRIPT WHERE ID_CORRIDA = @id AND SCRIPT = 'RETIRO' AND NUM = 1) AS NVARCHAR(4000)) AS o) x;

/* Teléfonos (telbnx.prg): limpieza, celular por plan de numeración, lada de 2 y 3 dígitos, banco, queja, repetidos */
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT x.p, CASE WHEN x.e = x.o THEN 1 ELSE 0 END, CONCAT(N'esperado=[', x.e, N'] obtenido=[', x.o, N']')
FROM (SELECT N'TEL: sub_mst (CUENTA|AREA|TELEFONO|TIPOTEL)' AS p,
             N'486-100|01477|7001234|4,486-100|0155|99999999|1,486-100|045|4771234567|5,486-100003|045|4771234567|5,486-102|0155|77777777|1,486-104|0155|44445555|4,486-104|044|5511111111|5' AS e,
             (SELECT STRING_AGG(LINEA, ',') WITHIN GROUP (ORDER BY NUM) FROM ops.SALIDA_LINEA WHERE ID_CORRIDA = @id AND ARCHIVO = 'TEL_SUBMST') AS o) x;
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT x.p, CASE WHEN x.e = x.o THEN 1 ELSE 0 END, CONCAT(N'esperado=[', x.e, N'] obtenido=[', x.o, N']')
FROM (SELECT N'TEL: SCBTEL 7 líneas de 137 con fecha y gestor' AS p, N'7|0|11022026|HOSP' AS e,
             CONCAT((SELECT COUNT(*) FROM ops.SALIDA_LINEA WHERE ID_CORRIDA = @id AND ARCHIVO = 'SCBTEL'), '|',
                    (SELECT COUNT(*) FROM ops.SALIDA_LINEA WHERE ID_CORRIDA = @id AND ARCHIVO = 'SCBTEL' AND DATALENGTH(LINEA) / 2 <> 137), '|',
                    (SELECT SUBSTRING(LINEA, 82, 8) FROM ops.SALIDA_LINEA WHERE ID_CORRIDA = @id AND ARCHIVO = 'SCBTEL' AND NUM = 1), '|',
                    (SELECT SUBSTRING(LINEA, 99, 4) FROM ops.SALIDA_LINEA WHERE ID_CORRIDA = @id AND ARCHIVO = 'SCBTEL' AND NUM = 1)) AS o) x;
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT x.p, CASE WHEN x.e = x.o THEN 1 ELSE 0 END, CONCAT(N'esperado=[', x.e, N'] obtenido=[', x.o, N']')
FROM (SELECT N'TEL: bitácora (quejas TELBAJ) y scripts de CYBER (vaciar remesa y procedimiento)' AS p, N'1|TRUNCATE TABLE RCVRY.JSP_TAB_TEL_REMESA_486;|EXECUTE RCVRY.JSP_TEL_REMESA_486_BANBAJ;' AS e,
             CONCAT((SELECT COUNT(*) FROM ops.BITACORA WHERE ID_CORRIDA = @id AND PASO = 'TELEFONOS' AND MENSAJE LIKE N'%quejas (TELBAJ): 1 %'), '|',
                    (SELECT SENTENCIA FROM ops.CYBER_SCRIPT WHERE ID_CORRIDA = @id AND SCRIPT = 'TEL_BORRA' AND NUM = 1), '|',
                    (SELECT SENTENCIA FROM ops.CYBER_SCRIPT WHERE ID_CORRIDA = @id AND SCRIPT = 'TEL_ACTUALIZA' AND NUM = 1)) AS o) x;
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT N'TEL: renglón del día en JSP_VALIDADOR_TELEFONOS con el total enviado',
       CASE WHEN SENTENCIA LIKE N'INSERT INTO RCVRY.JSP_VALIDADOR_TELEFONOS (CLIENTE, FECHA, TOTAL_TELS) SELECT ''486'', SYSDATE, 7 FROM DUAL WHERE NOT EXISTS%' THEN 1 ELSE 0 END, SENTENCIA
FROM ops.CYBER_SCRIPT WHERE ID_CORRIDA = @id AND SCRIPT = 'TEL_BORRA' AND NUM = 2;

/* Arribo automático a CYBER (02/11): bloques PL/SQL, remesas sin sqlldr y detección de SCBSDOS / SCBTEL subidos */
DECLARE @pl TABLE (SCRIPT VARCHAR(40), BLOQUE INT, PLSQL NVARCHAR(MAX));
INSERT INTO @pl EXEC ops.sp_arribar_cyber @id, 'TELEFONOS', @solo_mostrar = 1;
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT x.p, CASE WHEN x.e = x.o THEN 1 ELSE 0 END, CONCAT(N'esperado=[', x.e, N'] obtenido=[', x.o, N']')
FROM (SELECT N'ARRIBO TEL: TRUNCATE con EXECUTE IMMEDIATE, remesa con INSERT y procedimiento en bloque PL/SQL' AS p, N'1|1|1|7|1' AS e,
             CONCAT((SELECT COUNT(*) FROM @pl WHERE SCRIPT = 'TEL_BORRA' AND PLSQL LIKE N'BEGIN EXECUTE IMMEDIATE ''TRUNCATE TABLE RCVRY.JSP_TAB_TEL_REMESA_486''; INSERT INTO RCVRY.JSP_VALIDADOR_TELEFONOS%COMMIT; END;'), '|',
                    (SELECT COUNT(*) FROM @pl WHERE SCRIPT = 'TEL_REMESA' AND PLSQL LIKE N'%INSERT INTO RCVRY.JSP_TAB_TEL_REMESA_486 (CUENTA,AREA,TELEFONO,TIPOTEL) VALUES (''486-100'', ''01477'', ''7001234'', ''4'');%'), '|',
                    (SELECT COUNT(*) FROM @pl WHERE SCRIPT = 'TEL_ACTUALIZA' AND PLSQL = N'BEGIN RCVRY.JSP_TEL_REMESA_486_BANBAJ; COMMIT; END;'), '|',
                    (SELECT COUNT(*) FROM ops.CYBER_SCRIPT WHERE ID_CORRIDA = @id AND SCRIPT = 'TEL_REMESA'), '|',
                    (SELECT COUNT(*) FROM @pl WHERE PLSQL LIKE N'%exit%' OR PLSQL LIKE N'%EXIT%')  + 1) AS o) x;
DELETE FROM @pl;
INSERT INTO @pl EXEC ops.sp_arribar_cyber @id, 'CORREOS', @solo_mostrar = 1;
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT x.p, CASE WHEN x.e = x.o THEN 1 ELSE 0 END, CONCAT(N'esperado=[', x.e, N'] obtenido=[', x.o, N']')
FROM (SELECT N'ARRIBO CORREOS: bandera, remesa y JSP_CORREOS_486_BANBAJ en orden' AS p, N'MAIL_ACTIVA_BANDERA,MAIL_BORRA,MAIL_REMESA,MAIL_ACTUALIZA,MAIL_INACTIVA_BANDERA|1' AS e,
             CONCAT((SELECT STRING_AGG(SCRIPT, ',') WITHIN GROUP (ORDER BY O) FROM (SELECT DISTINCT SCRIPT, CASE SCRIPT WHEN 'MAIL_ACTIVA_BANDERA' THEN 1 WHEN 'MAIL_BORRA' THEN 2 WHEN 'MAIL_REMESA' THEN 3 WHEN 'MAIL_ACTUALIZA' THEN 4 ELSE 5 END AS O FROM @pl WHERE SCRIPT <> 'MAIL_INSERTA_NUEVOS') z), '|',
                    (SELECT COUNT(*) FROM @pl WHERE SCRIPT = 'MAIL_ACTUALIZA' AND PLSQL = N'BEGIN RCVRY.JSP_CORREOS_486_BANBAJ; COMMIT; END;')) AS o) x;

/* Stores de Banbaj en CYBER (18/12: en el servidor solo estaba 1 de 3): el diagnóstico dice cuál falta y el arribo
   se detiene antes de tocar CYBER (no vacía la tabla de trabajo ni prende la bandera) */
CREATE TABLE #cyber_objetos (OBJETO NVARCHAR(300), ESTATUS NVARCHAR(30));
INSERT INTO #cyber_objetos VALUES (N'RCVRY.JSP_CORREOS_486_BANBAJ', N'VALID'), (N'RCVRY.JSP_TELEFONOS_DEPURA_486', N'INVALID');
CREATE TABLE #cyber_errores (TEXTO NVARCHAR(1000));
INSERT INTO #cyber_errores VALUES (N'JSP_TELEFONOS_DEPURA_486 linea 47, col 5: PL/SQL: ORA-00942: table or view does not exist');
DECLARE @stf NVARCHAR(2000), @std NVARCHAR(2000), @sterr NVARCHAR(4000), @stn INT, @st_sl NVARCHAR(10) = cfg.fn_param('486', 'CYBER_SOLO_LECTURA'),
        @st_antes INT = (SELECT COUNT(*) FROM ops.BITACORA WHERE ID_CORRIDA = @id AND PASO = 'CYBER EJECUTA'),
        @st_id BIGINT = (SELECT MAX(ID) FROM ops.BITACORA);
DECLARE @ste NVARCHAR(MAX);
EXEC ops.sp_cyber_stores_estado '486', NULL, @stf OUTPUT, @std OUTPUT, @ste OUTPUT;
SET @std = CONCAT(@stf, '|', @std, '|', @ste);
EXEC pru.sp_igual N'STORES CYBER: dice cuál falta o está inválido',
     N'RCVRY.JSP_TEL_REMESA_486_BANBAJ, RCVRY.JSP_TELEFONOS_DEPURA_486|JSP_CORREOS_486_BANBAJ: VALID · JSP_TEL_REMESA_486_BANBAJ: no existe o el usuario de CYBER no tiene EXECUTE · JSP_TELEFONOS_DEPURA_486: INVALID|JSP_TELEFONOS_DEPURA_486 linea 47, col 5: PL/SQL: ORA-00942: table or view does not exist',
     @std;
UPDATE cfg.PARAMETRO SET VALOR = '0' WHERE CLIENTE = '486' AND CLAVE = 'CYBER_SOLO_LECTURA';
BEGIN TRY EXEC ops.sp_arribar_cyber @id, 'TELEFONOS'; END TRY BEGIN CATCH SELECT @stn = ERROR_NUMBER(), @sterr = ERROR_MESSAGE(); END CATCH;
DECLARE @sto NVARCHAR(4000) = CONCAT(@stn, '|', IIF(@sterr LIKE N'No se tocó CYBER: el store RCVRY.JSP_TEL_REMESA_486_BANBAJ no está listo%', 1, 0), '|',
                (SELECT COUNT(*) FROM ops.BITACORA WHERE ID_CORRIDA = @id AND PASO = 'CYBER EJECUTA') - @st_antes);
/* Solo el de correos: listo */
SET @stf = N'x'; EXEC ops.sp_cyber_stores_estado '486', N'RCVRY.JSP_CORREOS_486_BANBAJ', @stf OUTPUT, @std OUTPUT;
SET @sto = CONCAT(@sto, '|', ISNULL(@stf, N'listo'));
EXEC pru.sp_igual N'STORES CYBER: sin el store de teléfonos el arribo se detiene sin ejecutar nada en CYBER; el de correos sí está listo', N'50780|1|0|listo', @sto;
UPDATE cfg.PARAMETRO SET VALOR = @st_sl WHERE CLIENTE = '486' AND CLAVE = 'CYBER_SOLO_LECTURA';
DELETE FROM ops.BITACORA WHERE ID > @st_id AND ID_CORRIDA = @id AND PASO = 'ARRIBO TELEFONOS';   -- el arribo automático de abajo empieza sin este error
DROP TABLE #cyber_objetos; DROP TABLE #cyber_errores;

DECLARE @ar NVARCHAR(400), @ars NVARCHAR(2000) = N'';
/* Foto de pendientes con CYBER vacío: todas las cuentas del SCBSDOS y todos los teléfonos del SCBTEL faltan */
TRUNCATE TABLE stg.CYBER_DELQMST_ACT; TRUNCATE TABLE stg.CYBER_PHONE_G1; TRUNCATE TABLE stg.CYBER_HOSTUP;
EXEC ops.sp_arribo_base @id, @sin_bajar = 1;
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT x.p, CASE WHEN x.e = x.o THEN 1 ELSE 0 END, CONCAT(N'esperado=[', x.e, N'] obtenido=[', x.o, N']')
FROM (SELECT N'ARRIBO BASE: pendientes = cuentas del SCBSDOS y teléfonos del SCBTEL que no están en CYBER' AS p,
             CONCAT((SELECT COUNT(*) FROM ops.SALIDA_LINEA WHERE ID_CORRIDA = @id AND ARCHIVO = 'SCBSDOS'), '|0|', (SELECT COUNT(*) FROM ops.TELEFONO WHERE ID_CORRIDA = @id)) AS e,
             CONCAT((SELECT COUNT(*) FROM ops.ARRIBO_PENDIENTE WHERE ID_CORRIDA = @id AND TIPO = 'CUENTA'), '|',
                    (SELECT COUNT(*) FROM ops.ARRIBO_PENDIENTE WHERE ID_CORRIDA = @id AND TIPO = 'DOMICILIO'), '|',
                    (SELECT COUNT(*) FROM ops.ARRIBO_PENDIENTE WHERE ID_CORRIDA = @id AND TIPO = 'TELEFONO')) AS o) x;
EXEC ops.sp_arribo_automatico @fecha = '2026-11-02', @sin_bajar = 1, @resultado = @ar OUTPUT; SET @ars += @ar + N',';    -- nada subido
/* Validación de saldos del equipo (val.txt): cuentas activas del 486 por fecha de DMHOSTUP */
DECLARE @nsdos INT = (SELECT COUNT(*) FROM ops.SALIDA_LINEA WHERE ID_CORRIDA = @id AND ARCHIVO = 'SCBSDOS');
INSERT INTO stg.CYBER_DELQMST_ACT (CUENTA, DOMICILIO)
SELECT pru.fn_campo(LINEA, 'CUENTA'), pru.fn_campo(LINEA, 'DMADDR1') FROM ops.SALIDA_LINEA WHERE ID_CORRIDA = @id AND ARCHIVO = 'SCBSDOS';
/* DMHOSTUP por cuenta: una cuenta de la asignación todavía con el saldo anterior y otras 5 cuentas (de otro segmento)
   con DMHOSTUP del día. Por conteo global ya "coincidiría"; por cuenta todavía falta una. */
UPDATE stg.CYBER_DELQMST_ACT SET HOSTUP = N'20261102';
UPDATE stg.CYBER_DELQMST_ACT SET HOSTUP = N'20261030' WHERE CUENTA = (SELECT MIN(CUENTA) FROM stg.CYBER_DELQMST_ACT);
INSERT INTO stg.CYBER_DELQMST_ACT (CUENTA, DOMICILIO, HOSTUP) VALUES (N'486-OTRO1', NULL, N'20261102'), (N'486-OTRO2', NULL, N'20261102'),
       (N'486-OTRO3', NULL, N'20261102'), (N'486-OTRO4', NULL, N'20261102'), (N'486-OTRO5', NULL, N'20261102');
/* Recordatorio para subir los saldos: los archivos se avisaron hace 2 horas y faltan saldos -> un recordatorio;
   la vuelta siguiente (antes de ARRIBO_RECORDATORIO_MIN) no repite */
UPDATE cfg.PARAMETRO SET VALOR = N'60' WHERE CLIENTE = '486' AND CLAVE = 'ARRIBO_RECORDATORIO_MIN';
IF NOT EXISTS (SELECT 1 FROM ops.BITACORA WHERE ID_CORRIDA = @id AND PASO = 'AVISO ARCHIVOS') EXEC ops.sp_log @id, 'AVISO ARCHIVOS', 'OK', NULL, N'prueba';
UPDATE ops.BITACORA SET FECHA = DATEADD(HOUR, -2, SYSDATETIME()) WHERE ID_CORRIDA = @id AND PASO = 'AVISO ARCHIVOS';
EXEC ops.sp_arribo_automatico @fecha = '2026-11-02', @sin_bajar = 1, @resultado = @ar OUTPUT; SET @ars += @ar + N',';    -- saldos incompletos: espera
DECLARE @rec1 INT = (SELECT COUNT(*) FROM ops.BITACORA WHERE ID_CORRIDA = @id AND PASO = 'ARRIBO RECORDATORIO' AND ESTATUS = 'OK'),
        @rec_msg NVARCHAR(400) = (SELECT TOP (1) MENSAJE FROM ops.BITACORA WHERE ID_CORRIDA = @id AND PASO = 'ARRIBO RECORDATORIO');
EXEC ops.sp_arribo_automatico @fecha = '2026-11-02', @sin_bajar = 1, @resultado = @ar OUTPUT;                               -- antes de 60 minutos: no repite
DECLARE @rec_r NVARCHAR(600) = CONCAT(@rec1, '|', (SELECT COUNT(*) FROM ops.BITACORA WHERE ID_CORRIDA = @id AND PASO = 'ARRIBO RECORDATORIO'), '|',
                                      CASE WHEN @rec_msg LIKE CONCAT(N'%', @nsdos - 1, N' de ', @nsdos, N' cuentas del SCBSDOS con los saldos del día en CYBER (faltan 1)%') THEN 'AVANCE' ELSE @rec_msg END, '|',
                                      (SELECT COUNT(*) FROM mail.PLANTILLA WHERE CODIGO = 'RECORDATORIO_SALDOS_486'));
EXEC pru.sp_igual N'ARRIBO AUTO: recordatorio para subir los saldos cada ARRIBO_RECORDATORIO_MIN minutos mientras no están arriba', N'1|1|AVANCE|1', @rec_r;
UPDATE stg.CYBER_DELQMST_ACT SET HOSTUP = N'02/11/26';                                                 -- fecha del día (DD/MM/AA, como val.txt) en todas
EXEC ops.sp_arribo_automatico @fecha = '2026-11-02', @sin_bajar = 1, @resultado = @ar OUTPUT; SET @ars += @ar + N',';    -- saldos arriba: gescar NVA/REA y depuración de teléfonos (sin servidor vinculado -> ERROR)
EXEC ops.sp_arribo_automatico @fecha = '2026-11-02', @sin_bajar = 1, @resultado = @ar OUTPUT; SET @ars += @ar + N',';    -- teléfonos con error: los correos esperan
DELETE FROM ops.BITACORA WHERE ID_CORRIDA = @id AND PASO = 'ARRIBO TELEFONOS';
EXEC ops.sp_log @id, 'ARRIBO TELEFONOS', 'OK', 7, N'Prueba: depuración de teléfonos corregida';
EXEC ops.sp_arribo_automatico @fecha = '2026-11-02', @sin_bajar = 1, @resultado = @ar OUTPUT; SET @ars += @ar + N',';    -- teléfonos OK: correos; el SCBTEL aún no sube
INSERT INTO stg.CYBER_PHONE_G1 (CUENTA, AREA, TELEFONO) SELECT CUENTA2, AREA, TELEFONO FROM ops.TELEFONO WHERE ID_CORRIDA = @id;
EXEC ops.sp_arribo_automatico @fecha = '2026-11-02', @sin_bajar = 1, @resultado = @ar OUTPUT; SET @ars += @ar + N',';    -- SCBTEL arriba
EXEC ops.sp_arribo_automatico @fecha = '2026-11-02', @sin_bajar = 1, @resultado = @ar OUTPUT; SET @ars += @ar;           -- ya no repite
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT x.p, CASE WHEN x.e = x.o THEN 1 ELSE 0 END, CONCAT(N'esperado=[', x.e, N'] obtenido=[', x.o, N']')
FROM (SELECT N'ARRIBO AUTO (orden 17/11 y 19/11): saldos por DMHOSTUP con los gescar (también sin teléfono), luego depuración de teléfonos, correos después de teléfonos y al final el SCBTEL' AS p,
             N'ESPERANDO SALDOS,ESPERANDO SALDOS,SALDOS OK · TELEFONOS ERROR,DEPURACION DE TELEFONOS CON ERROR,CORREOS ERROR,SCBTEL OK,ARRIBO AUTOMATICO TERMINADO|1|1|1|1|2' AS e,
             CONCAT(@ars, '|',
                    (SELECT COUNT(*) FROM ops.BITACORA WHERE ID_CORRIDA = @id AND PASO = 'ARRIBO SALDOS' AND ESTATUS = 'OK'), '|',
                    (SELECT COUNT(*) FROM ops.BITACORA WHERE ID_CORRIDA = @id AND PASO = 'ARRIBO CORREOS' AND ESTATUS = 'ERROR'), '|',
                    (SELECT COUNT(*) FROM ops.BITACORA WHERE ID_CORRIDA = @id AND PASO = 'GESCAR SIN TELEFONO' AND ESTATUS = 'OK'), '|',
                    (SELECT COUNT(*) FROM ops.BITACORA WHERE ID_CORRIDA = @id AND PASO = 'ARRIBO SCBTEL' AND ESTATUS = 'OK'), '|',
                    (SELECT COUNT(*) FROM ops.BITACORA WHERE ID_CORRIDA = @id AND PASO = 'HALLAZGO'
                     AND (MENSAJE LIKE N'Depuración de % en CYBER con error:%' OR MENSAJE LIKE N'Gescar de cuentas sin teléfono con error:%'))) AS o) x;

/* Sin validación por DMHOSTUP (CYBER_HOSTUP_EXPR vacío): se detecta por lo pendiente.
   Día sin cuentas nuevas ni teléfonos nuevos: CYBER ya tiene todo salvo un domicilio que cambió.
   Los teléfonos se arriban de inmediato; los correos esperan a que el SCBSDOS suba el domicilio nuevo. */
UPDATE cfg.PARAMETRO SET VALOR = N'' WHERE CLIENTE = '486' AND CLAVE = 'CYBER_HOSTUP_EXPR';
TRUNCATE TABLE stg.CYBER_HOSTUP;
DELETE FROM ops.BITACORA WHERE ID_CORRIDA = @id AND PASO IN ('ARRIBO SALDOS', 'ARRIBO CORREOS', 'ARRIBO TELEFONOS', 'GESCAR SIN TELEFONO', 'ARRIBO SCBTEL', 'ARRIBO BASE', 'HALLAZGO');
DECLARE @cta_dom NVARCHAR(28) = (SELECT MIN(CUENTA) FROM stg.CYBER_DELQMST_ACT WHERE ISNULL(DOMICILIO, N'') <> N'');
UPDATE stg.CYBER_DELQMST_ACT SET DOMICILIO = N'DOMICILIO ANTERIOR' WHERE CUENTA = @cta_dom;
SET @ars = N'';
EXEC ops.sp_arribo_automatico @fecha = '2026-11-02', @sin_bajar = 1, @resultado = @ar OUTPUT; SET @ars += @ar + N',';    -- toma la foto (1 domicilio pendiente): los saldos no han subido
UPDATE s SET DOMICILIO = pru.fn_campo(l.LINEA, 'DMADDR1')
FROM stg.CYBER_DELQMST_ACT s JOIN ops.SALIDA_LINEA l ON l.ID_CORRIDA = @id AND l.ARCHIVO = 'SCBSDOS' AND pru.fn_campo(l.LINEA, 'CUENTA') = s.CUENTA
WHERE s.CUENTA = @cta_dom;
EXEC ops.sp_arribo_automatico @fecha = '2026-11-02', @sin_bajar = 1, @resultado = @ar OUTPUT; SET @ars += @ar;           -- SCBSDOS con el domicilio nuevo: saldos arriba y depuración de teléfonos
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT x.p, CASE WHEN x.e = x.o THEN 1 ELSE 0 END, CONCAT(N'esperado=[', x.e, N'] obtenido=[', x.o, N']')
FROM (SELECT N'ARRIBO AUTO sin DMHOSTUP y sin cuentas nuevas: los saldos se detectan por el domicilio pendiente y hasta entonces no hay depuración' AS p,
             N'0|1|0|ESPERANDO SALDOS,SALDOS OK · TELEFONOS ERROR' AS e,
             CONCAT((SELECT COUNT(*) FROM ops.ARRIBO_PENDIENTE WHERE ID_CORRIDA = @id AND TIPO = 'CUENTA'), '|',
                    (SELECT COUNT(*) FROM ops.ARRIBO_PENDIENTE WHERE ID_CORRIDA = @id AND TIPO = 'DOMICILIO'), '|',
                    (SELECT COUNT(*) FROM ops.ARRIBO_PENDIENTE WHERE ID_CORRIDA = @id AND TIPO = 'TELEFONO'), '|', @ars) AS o) x;
TRUNCATE TABLE stg.CYBER_DELQMST_ACT; TRUNCATE TABLE stg.CYBER_PHONE_G1;
UPDATE cfg.PARAMETRO SET VALOR = N'to_char(DMHOSTUP, ''YYYYMMDD'')' WHERE CLIENTE = '486' AND CLAVE = 'CYBER_HOSTUP_EXPR';

/* Dos asignaciones el mismo día (DMHOSTUP es solo fecha): la validación de saldos es por cuenta de cada asignación.
   B = mismo segmento otra vez (las mismas cuentas que la corrida de arriba); C = otro segmento (cuentas que no estaban). */
DECLARE @fA DATE = (SELECT FECHA_PROCESO FROM ops.CORRIDA WHERE ID_CORRIDA = @id), @dB INT, @dC INT, @o2 INT, @w2 INT,
        @r2 NVARCHAR(400), @rs2 NVARCHAR(2000) = N'', @hoy2 NVARCHAR(8);
DECLARE @ant_saldos TABLE (FECHA DATETIME2(0), ESTATUS VARCHAR(15), REGISTROS INT, MENSAJE NVARCHAR(MAX));
SET @hoy2 = CONVERT(CHAR(8), @fA, 112);
SELECT @o2 = (SELECT ISNULL(SUM(x.ANCHO), 0) FROM cfg.SALIDA x WHERE x.CLIENTE = '486' AND x.ARCHIVO = 'SCBSDOS' AND x.ACTIVO = 1 AND x.ORDEN < s.ORDEN), @w2 = s.ANCHO
FROM cfg.SALIDA s WHERE s.CLIENTE = '486' AND s.ARCHIVO = 'SCBSDOS' AND s.ACTIVO = 1 AND s.CAMPO = 'CUENTA';
INSERT INTO ops.CORRIDA (CLIENTE, PROCESO, FECHA_PROCESO, ESTATUS) VALUES ('486', 'ASIG', @fA, 'OK'); SET @dB = SCOPE_IDENTITY();
INSERT INTO ops.CORRIDA (CLIENTE, PROCESO, FECHA_PROCESO, ESTATUS) VALUES ('486', 'ASIG', @fA, 'OK'); SET @dC = SCOPE_IDENTITY();
INSERT INTO ops.SALIDA_LINEA (ID_CORRIDA, ARCHIVO, NUM, LINEA) SELECT @dB, ARCHIVO, NUM, LINEA FROM ops.SALIDA_LINEA WHERE ID_CORRIDA = @id AND ARCHIVO = 'SCBSDOS';
INSERT INTO ops.SALIDA_LINEA (ID_CORRIDA, ARCHIVO, NUM, LINEA)
SELECT @dC, ARCHIVO, NUM, STUFF(LINEA, @o2 + 1, @w2, LEFT(CONCAT(N'486-C', NUM) + REPLICATE(N' ', @w2), @w2)) FROM ops.SALIDA_LINEA WHERE ID_CORRIDA = @id AND ARCHIVO = 'SCBSDOS';
/* La corrida de arriba (A) ya subió sus saldos: todas sus cuentas con DMHOSTUP del día */
TRUNCATE TABLE stg.CYBER_DELQMST_ACT;
INSERT INTO stg.CYBER_DELQMST_ACT (CUENTA, DOMICILIO, HOSTUP) SELECT CUENTA, NULL, @hoy2 FROM ops.fn_arribo_cuentas_sdos(@id);
/* 1. C (otro segmento, mismo número de cuentas): antes se daba por subido con los saldos de A; ahora espera los suyos */
EXEC ops.sp_arribo_automatico @fecha = @fA, @sin_bajar = 1, @resultado = @r2 OUTPUT, @id_corrida = @dC; SET @rs2 += @r2 + N',';
INSERT INTO stg.CYBER_DELQMST_ACT (CUENTA, DOMICILIO, HOSTUP) SELECT CUENTA, NULL, @hoy2 FROM ops.fn_arribo_cuentas_sdos(@dC);
EXEC ops.sp_arribo_automatico @fecha = @fA, @sin_bajar = 1, @resultado = @r2 OUTPUT, @id_corrida = @dC; SET @rs2 += LEFT(@r2, 9) + N',';
/* 2. B (mismo segmento) mientras A todavía no tiene sus saldos arriba: espera a A */
INSERT INTO @ant_saldos SELECT FECHA, ESTATUS, REGISTROS, MENSAJE FROM ops.BITACORA WHERE ID_CORRIDA = @id AND PASO = 'ARRIBO SALDOS';
DELETE FROM ops.BITACORA WHERE ID_CORRIDA = @id AND PASO = 'ARRIBO SALDOS';
EXEC ops.sp_arribo_automatico @fecha = @fA, @sin_bajar = 1, @resultado = @r2 OUTPUT, @id_corrida = @dB; SET @rs2 += REPLACE(@r2, CAST(@id AS VARCHAR(12)), 'A') + N',';
INSERT INTO ops.BITACORA (ID_CORRIDA, FECHA, PASO, ESTATUS, REGISTROS, MENSAJE) SELECT @id, FECHA, 'ARRIBO SALDOS', ESTATUS, REGISTROS, MENSAJE FROM @ant_saldos;
/* 3. A ya arriba y B trae solo cuentas de A: no se puede validar por fecha. Aviso una vez y marca a mano. */
EXEC ops.sp_arribo_automatico @fecha = @fA, @sin_bajar = 1, @resultado = @r2 OUTPUT, @id_corrida = @dB; SET @rs2 += @r2 + N',';
EXEC ops.sp_arribo_automatico @fecha = @fA, @sin_bajar = 1, @resultado = @r2 OUTPUT, @id_corrida = @dB; SET @rs2 += @r2 + N',';
EXEC ops.sp_marcar_arribo @dB, 'SALDOS';
EXEC ops.sp_arribo_automatico @fecha = @fA, @sin_bajar = 1, @resultado = @r2 OUTPUT, @id_corrida = @dB; SET @rs2 += LEFT(@r2, 9);
SET @rs2 = CONCAT(@rs2, '|', (SELECT COUNT(*) FROM ops.BITACORA WHERE ID_CORRIDA = @dB AND PASO = 'ARRIBO SALDOS' AND ESTATUS = 'AVISO'), '|',
                  (SELECT COUNT(*) FROM ops.BITACORA WHERE ID_CORRIDA = @dB AND PASO = 'ARRIBO SALDOS' AND ESTATUS = 'OK' AND MENSAJE LIKE N'%marcado a mano%'), '|',
                  (SELECT COUNT(*) FROM ops.BITACORA WHERE ID_CORRIDA = @dC AND PASO = 'ARRIBO SALDOS' AND ESTATUS = 'OK' AND MENSAJE LIKE N'%cuentas de esta asignación con DMHOSTUP del día%'));
/* Limpieza: las corridas de prueba no deben quedar (IDs fijos en las pruebas siguientes) */
DECLARE @lim NVARCHAR(MAX) = (SELECT STRING_AGG(CAST(CONCAT(N'DELETE FROM ', QUOTENAME(SCHEMA_NAME(t.schema_id)), N'.', QUOTENAME(t.name),
                                                            N' WHERE ID_CORRIDA IN (', @dB, N',', @dC, N');') AS NVARCHAR(MAX)), N' ')
                              FROM sys.tables t JOIN sys.columns c ON c.object_id = t.object_id AND c.name = 'ID_CORRIDA'
                              WHERE t.name <> 'CORRIDA');
EXEC (@lim);
DELETE FROM ops.CORRIDA WHERE ID_CORRIDA IN (@dB, @dC);
DECLARE @d_reseed INT = @dB - 1;
DBCC CHECKIDENT ('ops.CORRIDA', RESEED, @d_reseed) WITH NO_INFOMSGS;
TRUNCATE TABLE stg.CYBER_DELQMST_ACT;
EXEC pru.sp_igual N'ARRIBO AUTO: dos asignaciones el mismo día; saldos por cuenta de cada una (otro segmento espera los suyos; mismo segmento espera a la primera y luego se marca a mano)',
     N'ESPERANDO SALDOS,SALDOS OK,ESPERANDO SALDOS DE LA CORRIDA A,SALDOS POR MARCAR A MANO,SALDOS POR MARCAR A MANO,SALDOS OK|1|1|1', @rs2;
/* Continuar a mano (job apagado): cuadre de pagos de la actualización y arribo de las asignaciones del día, sin arrancar corridas */
DECLARE @cont NVARCHAR(400) = N'OK', @cont_esp NVARCHAR(40) = CONCAT(N'OK|', (SELECT COUNT(*) FROM ops.CORRIDA WHERE FECHA_PROCESO = '2026-11-02' AND PROCESO = 'ASIG'));
BEGIN TRY
    EXEC ops.sp_continuar_a_mano @fecha = '2026-11-02', @sin_bajar = 1;
END TRY
BEGIN CATCH
    SET @cont = ERROR_MESSAGE();
END CATCH;
SET @cont = CONCAT(@cont, '|', (SELECT COUNT(*) FROM ops.CORRIDA WHERE FECHA_PROCESO = '2026-11-02' AND PROCESO = 'ASIG'));
EXEC pru.sp_igual N'CONTINUAR A MANO: ops.sp_continuar_a_mano sigue el día sin arrancar corridas nuevas', @cont_esp, @cont;

/* Retiro automático (sql/77): tope por segmento y hallazgo al equipo de asignaciones */
DECLARE @rap BIT, @rap1 BIT, @cta1 VARCHAR(20), @ntdc INT = (SELECT COUNT(*) FROM dat.DAT_486 WHERE SEGMENTO2 = 'TDC');
UPDATE cfg.PARAMETRO SET VALOR = '1' WHERE CLIENTE = '486' AND CLAVE = 'RETIRO_AUTOMATICO';
SELECT TOP (1) @cta1 = RIESGO FROM dat.DAT_486 WHERE SEGMENTO2 = 'TDC' ORDER BY RIESGO;
INSERT INTO ops.DEVOLUCION (ID_CORRIDA, CLIENTE, CUENTA, SEGMENTO2, MOTIVO, ORIGEN) VALUES (@id, '486', @cta1, 'TDC', 'PRUEBA', 'PRUEBA');
EXEC ops.sp_retiro_decidir @id, @rap1 OUTPUT;                -- 1 de @ntdc: dentro del tope si @ntdc >= 2
INSERT INTO ops.DEVOLUCION (ID_CORRIDA, CLIENTE, CUENTA, SEGMENTO2, MOTIVO, ORIGEN)
SELECT @id, '486', RIESGO, 'TDC', 'PRUEBA', 'PRUEBA' FROM dat.DAT_486 WHERE SEGMENTO2 = 'TDC' AND RIESGO <> @cta1;
EXEC ops.sp_retiro_decidir @id, @rap OUTPUT;                 -- todo el segmento: 100 % > 50 %
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT x.p, CASE WHEN x.e = x.o THEN 1 ELSE 0 END, CONCAT(N'esperado=[', x.e, N'] obtenido=[', x.o, N']')
FROM (SELECT N'RETIRO AUTO: se aplica solo dentro del tope; con todo el segmento se detiene y avisa a asignaciones' AS p,
             CONCAT(CASE WHEN @ntdc >= 2 THEN 1 ELSE 0 END, '|0|', @ntdc, '|1|1') AS e,
             CONCAT(@rap1, '|', @rap, '|',
                    (SELECT COUNT(*) FROM ops.DEVOLUCION WHERE ID_CORRIDA = @id AND PROCESADA = 0), '|',
                    (SELECT COUNT(*) FROM ops.BITACORA WHERE ID_CORRIDA = @id AND PASO = 'RETIRO AUTOMATICO' AND ESTATUS = 'AVISO' AND MENSAJE LIKE N'%supera el tope de 50.00[%]%'), '|',
                    (SELECT COUNT(*) FROM ops.BITACORA WHERE ID_CORRIDA = @id AND PASO = 'HALLAZGO' AND MENSAJE LIKE N'Retiro detenido: supera el tope:%')) AS o) x;
DELETE FROM ops.DEVOLUCION WHERE ID_CORRIDA = @id AND PROCESADA = 0;
UPDATE cfg.PARAMETRO SET VALOR = '0' WHERE CLIENTE = '486' AND CLAVE = 'RETIRO_AUTOMATICO';

/* Cierre del retiro: plan de pasos (la corrida ya aplicó su retiro) */
DECLARE @rc TABLE (PASO INT, QUE VARCHAR(30), DETALLE NVARCHAR(400), ESTADO VARCHAR(20));
INSERT INTO @rc EXEC ops.sp_retiro_cerrar @id, @solo_mostrar = 1;
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT x.p, CASE WHEN x.e = x.o THEN 1 ELSE 0 END, CONCAT(N'esperado=[', x.e, N'] obtenido=[', x.o, N']')
FROM (SELECT N'RETIRO CERRAR: archivos+ZIP+correo y RETIRO en CYBER pendientes (ya no hay copia de la devolución a Cyber_00)' AS p,
             N'RETIRO ARCHIVOS:PENDIENTE,RETIRO CYBER:PENDIENTE|0' AS e,
             CONCAT((SELECT STRING_AGG(CONCAT(QUE, ':', ESTADO), ',') WITHIN GROUP (ORDER BY PASO) FROM @rc), '|',
                    (SELECT COUNT(*) FROM @rc WHERE QUE = 'RETIRO DEVOL CYBER')) AS o) x;

/* Correo de hallazgos: solo al equipo de asignaciones, con tabla armada y escapada */
DECLARE @hz TABLE (PARA NVARCHAR(MAX), CC NVARCHAR(MAX), CCO NVARCHAR(MAX), ASUNTO NVARCHAR(255), CUERPO NVARCHAR(MAX), ADJ NVARCHAR(MAX));
INSERT INTO @hz EXEC mail.sp_hallazgo @id, N'Prueba de hallazgo', N'Detalle <b>escapado</b>', N'Nada', N'[{"Segmento":"TDC","Porcentaje":"80%"}]', 1;
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT N'HALLAZGO: va a asignaciones (sin Operación ni AEM), asunto con el tipo y tabla HTML',
       CASE WHEN PARA LIKE N'%asig.486.cdmx@sertec.com.mx%' AND ISNULL(PARA, N'') + ISNULL(CC, N'') + ISNULL(CCO, N'') NOT LIKE N'%soluciones%'
                 AND ISNULL(PARA, N'') + ISNULL(CC, N'') + ISNULL(CCO, N'') NOT LIKE N'%aem.%'
                 AND ASUNTO LIKE N'Banbaj 486: Prueba de hallazgo (corrida%' AND CUERPO LIKE N'%<th %>Segmento</th>%<td %>80[%]</td>%'
                 AND CUERPO LIKE N'%Detalle &lt;b&gt;escapado&lt;/b&gt;%' THEN 1 ELSE 0 END,
       LEFT(CONCAT(PARA, ' | ', ASUNTO), 4000)
FROM @hz;

/* Aviso de archivos listos para arribar: a asignaciones, con los planos que se suben (no las remesas) y qué sigue */
DELETE FROM @hz;
INSERT INTO @hz EXEC ops.sp_aviso_archivos @id, @solo_prueba = 1;
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT N'AVISO ARCHIVOS: a asignaciones con carpeta, SCBSDOS/SCBTEL/gescar (sin remesas) y qué sigue; sin copia a Cyber_00',
       CASE WHEN PARA LIKE N'%asig.486.cdmx@sertec.com.mx%' AND ISNULL(PARA, N'') + ISNULL(CC, N'') + ISNULL(CCO, N'') NOT LIKE N'%aem.%'
                 AND ASUNTO LIKE N'Banbaj 486: archivos listos para arribar (ASIG, corrida%'
                 AND CUERPO LIKE N'%_corrida%' AND CUERPO LIKE N'%>SCBSDOS.TXT</td>%' AND CUERPO LIKE N'%>SCBTEL.TXT</td>%'
                 AND CUERPO LIKE N'%>SCBACTH_486.TXT</td>%' AND CUERPO NOT LIKE N'%sub[_]mst%'
                 AND CUERPO LIKE N'%Subir el SCBSDOS%' AND CUERPO LIKE N'%No subir el SCBTEL antes%' AND CUERPO LIKE N'%Hubo retiro%' AND CUERPO NOT LIKE N'%MX[_]G1MCT[_]DVBJIG%' AND CUERPO NOT LIKE N'%Cyber[_]00%' THEN 1 ELSE 0 END,
       LEFT(CONCAT(ASUNTO, ' | ', CUERPO), 4000)
FROM @hz;

/* Orden del arribo (17/11): la remesa de teléfonos en CYBER debe cuadrar con nuestro archivo antes del store */
DECLARE @nt INT = (SELECT COUNT(*) FROM ops.TELEFONO WHERE ID_CORRIDA = @id), @ve INT = 0, @rv NVARCHAR(4000);
BEGIN TRY
    EXEC ops.sp_tel_remesa_validar @id, @conteo_cyber = 3;
END TRY
BEGIN CATCH
    SET @ve = ERROR_NUMBER();
END CATCH;
EXEC ops.sp_tel_remesa_validar @id, @conteo_cyber = @nt;
SET @rv = CONCAT(@ve, '|', (SELECT COUNT(*) FROM ops.BITACORA WHERE ID_CORRIDA = @id AND PASO = 'TEL REMESA VALIDADA' AND ESTATUS = 'ERROR'
                            AND MENSAJE LIKE CONCAT(N'%JSP[_]TAB[_]TEL[_]REMESA[_]486: 3 · nuestro archivo de teléfonos: ', @nt, N'%')), '|',
                 (SELECT COUNT(*) FROM ops.BITACORA WHERE ID_CORRIDA = @id AND PASO = 'TEL REMESA VALIDADA' AND ESTATUS = 'OK'));
EXEC pru.sp_igual N'ARRIBO TEL: la remesa en CYBER que no cuadra con nuestro archivo detiene el store (50776); la que cuadra pasa', N'50776|1|1', @rv;
/* El SCBTEL y los gescar esperan su paso: la exportación los omite y cada aviso dice qué sigue */
DECLARE @px TABLE (ORDEN INT, TIPO VARCHAR(10), ARCHIVO VARCHAR(50), RUTA NVARCHAR(400), CHARSET VARCHAR(30), EOL VARCHAR(4), ENCABEZADO BIT, LINEAS INT, COMANDO NVARCHAR(4000));
INSERT INTO @px EXEC ops.sp_exportar_salidas @id_corrida = @id, @solo_mostrar = 1, @excluir = N'SCBTEL,GESCAR_NVA,GESCAR_REA';
SET @rv = CONCAT((SELECT COUNT(*) FROM @px WHERE ARCHIVO IN ('SCBTEL', 'GESCAR_NVA', 'GESCAR_REA')), '|', (SELECT COUNT(*) FROM @px WHERE ARCHIVO = 'SCBSDOS'));
DELETE FROM @hz;
INSERT INTO @hz EXEC ops.sp_aviso_archivos @id, @solo = 'SCBTEL', @solo_prueba = 1;
INSERT INTO @hz EXEC ops.sp_aviso_archivos @id, @solo = 'GESCAR_NVA,GESCAR_REA', @solo_prueba = 1;
SET @rv = CONCAT(@rv, '|', (SELECT COUNT(*) FROM @hz WHERE CUERPO LIKE N'%Ya pueden subir el SCBTEL%' AND CUERPO LIKE N'%depuración de correos%'), '|',
                 (SELECT COUNT(*) FROM @hz WHERE CUERPO LIKE N'%Ya subieron los saldos%'));
EXEC pru.sp_igual N'ARRIBO: la exportación omite el SCBTEL y los gescar diferidos; avisos de SCBTEL (tras la depuración) y de gescar (tras los saldos)', N'0|1|1|1', @rv;

/* op9.prg: las cuentas nuevas guardan sus teléfonos como AREA + TELEFONO; las existentes, como llegan */
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT x.p, CASE WHEN x.e = x.o THEN 1 ELSE 0 END, CONCAT(N'esperado=[', x.e, N'] obtenido=[', x.o, N']')
FROM (SELECT N'TEL DAT: nueva normalizada (op9), existente tal como llega' AS p, N'0454771234567|5599999999' AS e,
             CONCAT((SELECT TEL1 FROM dat.DAT_486 WHERE RIESGO = '1000000003'), '|', (SELECT TEL1 FROM dat.DAT_486 WHERE RIESGO = '1000000001')) AS o) x;

/* Correos (email.PRG): minúsculas, con @, sin "no tiene", uno por cuenta */
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT x.p, CASE WHEN x.e = x.o THEN 1 ELSE 0 END, CONCAT(N'esperado=[', x.e, N'] obtenido=[', x.o, N']')
FROM (SELECT N'MAIL: sub_mail (CUENTA2|CORREO) y scripts de CYBER' AS p,
             N'486-100003|persona.tres@correo.com,486-102|uno@correo.com|TRUNCATE TABLE RCVRY.JSP_TAB_MAIL_REMESA_486;|EXECUTE RCVRY.JSP_CORREOS_486_BANBAJ;' AS e,
             CONCAT((SELECT STRING_AGG(LINEA, ',') WITHIN GROUP (ORDER BY NUM) FROM ops.SALIDA_LINEA WHERE ID_CORRIDA = @id AND ARCHIVO = 'MAIL_SUBMAIL'), '|',
                    (SELECT SENTENCIA FROM ops.CYBER_SCRIPT WHERE ID_CORRIDA = @id AND SCRIPT = 'MAIL_BORRA' AND NUM = 1), '|',
                    (SELECT SENTENCIA FROM ops.CYBER_SCRIPT WHERE ID_CORRIDA = @id AND SCRIPT = 'MAIL_ACTUALIZA' AND NUM = 1)) AS o) x;
/* 19/11: el gescar sin teléfono sale con la asignación, de nuestros teléfonos (nuevas y reasignadas sin renglón en ops.TELEFONO) */
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT x.p, CASE WHEN x.e = x.o THEN 1 ELSE 0 END, CONCAT(N'esperado=[', x.e, N'] obtenido=[', x.o, N']')
FROM (SELECT N'GESCAR sin teléfono: sale con la asignación, de las nuevas y reasignadas sin teléfono en nuestro archivo' AS p,
             CONCAT((SELECT STRING_AGG(CAST(d.CUENTA2 AS NVARCHAR(MAX)), ',') WITHIN GROUP (ORDER BY d.CUENTA2) FROM dat.HISTORIA_FOLIO d
                     WHERE d.CLIENTE = '486' AND d.ID_CORRIDA_ALTA = @id
                       AND NOT EXISTS (SELECT 1 FROM ops.TELEFONO t WHERE t.ID_CORRIDA = @id AND t.CUENTA2 = d.CUENTA2)), '|0') AS e,
             CONCAT((SELECT STRING_AGG(CAST(SUBSTRING(RTRIM(LEFT(LINEA, 29)), 5, 25) AS NVARCHAR(MAX)), ',') WITHIN GROUP (ORDER BY SUBSTRING(RTRIM(LEFT(LINEA, 29)), 5, 25))
                     FROM ops.SALIDA_LINEA WHERE ID_CORRIDA = @id AND ARCHIVO = 'GESCAR_SINTEL'), '|',
                    (SELECT COUNT(*) FROM ops.SALIDA_LINEA WHERE ID_CORRIDA = @id AND ARCHIVO = 'GESCAR_SINTEL' AND DATALENGTH(LINEA) / 2 <> 119)) AS o) x;
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT x.p, CASE WHEN x.e = x.o THEN 1 ELSE 0 END, CONCAT(N'esperado=[', x.e, N'] obtenido=[', x.o, N']')
FROM (SELECT N'MAIL: banderas de CYBER (id_proc 416) al inicio y al final' AS p,
             N'UPDATE RCVRY.RPT_LOG_CYBER_REG SET STATUS=1, ETAPA=''INICIA ACTUALIZACION ADDRESS 486'', ACTIVADO=SYSDATE  where id_proc=416;|UPDATE RCVRY.RPT_LOG_CYBER_REG SET STATUS=0, ETAPA=''FINALIZA ACTUALIZACION ADDRESS G1 486'' where id_proc=416;' AS e,
             CONCAT((SELECT SENTENCIA FROM ops.CYBER_SCRIPT WHERE ID_CORRIDA = @id AND SCRIPT = 'MAIL_ACTIVA_BANDERA' AND NUM = 1), '|',
                    (SELECT SENTENCIA FROM ops.CYBER_SCRIPT WHERE ID_CORRIDA = @id AND SCRIPT = 'MAIL_INACTIVA_BANDERA' AND NUM = 2)) AS o) x;

/* El DAT para MIS (DAT486_<fecha>.csv) ya no se genera */
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT x.p, CASE WHEN x.e = x.o THEN 1 ELSE 0 END, CONCAT(N'esperado=[', x.e, N'] obtenido=[', x.o, N']')
FROM (SELECT N'MIS: ya no se genera el DAT en CSV para MIS' AS p, N'0|0' AS e,
             CONCAT((SELECT COUNT(*) FROM ops.SALIDA_LINEA WHERE ID_CORRIDA = @id AND ARCHIVO LIKE 'DAT[_]MIS%'), '|',
                    (SELECT COUNT(*) FROM cfg.SALIDA_ARCHIVO WHERE CLIENTE = '486' AND ARCHIVO LIKE 'DAT[_]MIS%')) AS o) x;

/* Bases maestras completas (todas las columnas) */
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT x.p, CASE WHEN x.e = x.o THEN 1 ELSE 0 END, CONCAT(N'esperado=[', x.e, N'] obtenido=[', x.o, N']')
FROM (SELECT N'BASE: maestras guardadas completas (renglones, encabezados y un valor; solo la última)' AS p, N'4|100|1000000001|6|115|1' AS e,
             CONCAT((SELECT REGISTROS FROM dat.BASE_RECIBIDA_ARCHIVO WHERE ID_CORRIDA = @id AND CODIGO = 'MAESTRA_TDC'), '|',
                    (SELECT COUNT(*) FROM dat.BASE_RECIBIDA_ARCHIVO a CROSS APPLY OPENJSON(a.ENCABEZADOS) j WHERE a.ID_CORRIDA = @id AND a.CODIGO = 'MAESTRA_TDC'), '|',
                    (SELECT JSON_VALUE(DATOS, '$."ACC_NUM"') FROM dat.BASE_RECIBIDA WHERE ID_CORRIDA = @id AND CODIGO = 'MAESTRA_TDC' AND FILA = 2), '|',
                    (SELECT REGISTROS FROM dat.BASE_RECIBIDA_ARCHIVO WHERE ID_CORRIDA = @id AND CODIGO = 'MAESTRA_CONSUMO'), '|',
                    (SELECT COUNT(*) FROM dat.BASE_RECIBIDA_ARCHIVO a CROSS APPLY OPENJSON(a.ENCABEZADOS) j WHERE a.ID_CORRIDA = @id AND a.CODIGO = 'MAESTRA_CONSUMO'), '|',
                    (SELECT COUNT(DISTINCT ID_CORRIDA) FROM dat.BASE_RECIBIDA WHERE CODIGO = 'MAESTRA_TDC')) AS o) x;

/* Gescar (ges_nuevas_rea.prg y ges_retiro.prg): 119 posiciones */
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT x.p, CASE WHEN x.e = x.o THEN 1 ELSE 0 END, CONCAT(N'esperado=[', x.e, N'] obtenido=[', x.o, N']')
FROM (SELECT N'GESCAR: nuevas, reasignadas y retiro (líneas y ancho)' AS p, N'4|1|2|0' AS e,
             CONCAT((SELECT COUNT(*) FROM ops.SALIDA_LINEA WHERE ID_CORRIDA = @id AND ARCHIVO = 'GESCAR_NVA'), '|',
                    (SELECT COUNT(*) FROM ops.SALIDA_LINEA WHERE ID_CORRIDA = @id AND ARCHIVO = 'GESCAR_REA'), '|',
                    (SELECT COUNT(*) FROM ops.SALIDA_LINEA WHERE ID_CORRIDA = @id AND ARCHIVO = 'GESCAR_RETIRO'), '|',
                    (SELECT COUNT(*) FROM ops.SALIDA_LINEA WHERE ID_CORRIDA = @id AND ARCHIVO LIKE 'GESCAR%' AND DATALENGTH(LINEA) / 2 <> 119)) AS o) x;
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT x.p, CASE WHEN x.e = x.o THEN 1 ELSE 0 END, CONCAT(N'esperado=[', x.e, N'] obtenido=[', x.o, N']')
FROM (SELECT N'GESCAR: campos de la línea' AS p,
             N'2001486-100001|11022026|000RSR1|aaxrh|CUENTA NUEVA ASIGNADA.#2001486-500|CUENTA REASIGNADA.#2001486-101|RETIRO DE CUENTA.' AS e,
             CONCAT((SELECT CONCAT(RTRIM(LEFT(LINEA, 29)), '|', SUBSTRING(LINEA, 30, 8), '|', SUBSTRING(LINEA, 47, 7), '|', RTRIM(SUBSTRING(LINEA, 56, 8)), '|', RTRIM(SUBSTRING(LINEA, 64, 56)))
                     FROM ops.SALIDA_LINEA WHERE ID_CORRIDA = @id AND ARCHIVO = 'GESCAR_NVA' AND NUM = 1), '#',
                    (SELECT CONCAT(RTRIM(LEFT(LINEA, 29)), '|', RTRIM(SUBSTRING(LINEA, 64, 56))) FROM ops.SALIDA_LINEA WHERE ID_CORRIDA = @id AND ARCHIVO = 'GESCAR_REA' AND NUM = 1), '#',
                    (SELECT CONCAT(RTRIM(LEFT(LINEA, 29)), '|', RTRIM(SUBSTRING(LINEA, 64, 56))) FROM ops.SALIDA_LINEA WHERE ID_CORRIDA = @id AND ARCHIVO = 'GESCAR_RETIRO' AND NUM = 1)) AS o) x;

DECLARE @lin NVARCHAR(4000) = (SELECT l.LINEA FROM ops.SALIDA_LINEA l WHERE l.ID_CORRIDA = @id AND l.ARCHIVO = 'SCBSDOS'
                               AND l.LINEA LIKE N'____486-100001 %');
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT x.p, CASE WHEN x.e = x.o OR (x.e IS NULL AND x.o IS NULL) THEN 1 ELSE 0 END, CONCAT(N'esperado=[', x.e, N'] obtenido=[', x.o, N']')
FROM (SELECT N'SCBSDOS: líneas generadas' AS p, CAST(N'8' AS NVARCHAR(4000)) AS e, CAST((SELECT CAST(COUNT(*) AS NVARCHAR(10)) FROM ops.SALIDA_LINEA WHERE ID_CORRIDA = @id AND ARCHIVO = 'SCBSDOS') AS NVARCHAR(4000)) AS o) x;
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT x.p, CASE WHEN x.e = x.o OR (x.e IS NULL AND x.o IS NULL) THEN 1 ELSE 0 END, CONCAT(N'esperado=[', x.e, N'] obtenido=[', x.o, N']')
FROM (SELECT N'SCBSDOS: todas miden 1559' AS p, CAST(N'0' AS NVARCHAR(4000)) AS e, CAST((SELECT CAST(COUNT(*) AS NVARCHAR(10)) FROM ops.SALIDA_LINEA WHERE ID_CORRIDA = @id AND ARCHIVO = 'SCBSDOS' AND DATALENGTH(LINEA) / 2 <> 1559) AS NVARCHAR(4000)) AS o) x;
/* DAT actualizado en TXT (|) al terminar la asignación: todo el DAT, mismo número de campos en cada línea, con encabezado */
DECLARE @dtx NVARCHAR(400), @ndt INT = (SELECT COUNT(*) FROM ops.SALIDA_LINEA WHERE ID_CORRIDA = @id AND ARCHIVO = 'DAT_TXT_ASIG');
SET @dtx = CONCAT(CASE WHEN @ndt > 0 AND @ndt = (SELECT COUNT(*) FROM dat.DAT_486) THEN 'TODO EL DAT' ELSE CONCAT(@ndt, ' de ', (SELECT COUNT(*) FROM dat.DAT_486)) END, '|',
    (SELECT COUNT(*) FROM ops.SALIDA_LINEA WHERE ID_CORRIDA = @id AND ARCHIVO = 'DAT_TXT_ASIG'
       AND LEN(LINEA + N'x') - LEN(REPLACE(LINEA, N'|', N'') + N'x') + 1 <> (SELECT COUNT(*) FROM cfg.SALIDA WHERE CLIENTE = '486' AND ARCHIVO = 'DAT_TXT_ASIG' AND ACTIVO = 1)), '|',
    (SELECT COUNT(*) FROM cfg.SALIDA WHERE CLIENTE = '486' AND ARCHIVO = 'DAT_TXT_ASIG' AND ACTIVO = 1 AND CAMPO IN ('RIESGO', 'CUENTA', 'CUENTA2', 'SALDO1', 'CTA_BANCO')), '|',
    (SELECT CONCAT(SEPARADOR, ENCABEZADO, COMILLAS, ' ', NOMBRE) FROM cfg.SALIDA_ARCHIVO WHERE CLIENTE = '486' AND ARCHIVO = 'DAT_TXT_ASIG'));
EXEC pru.sp_igual N'DAT TXT: al terminar la asignación queda el DAT completo delimitado por | (mismo número de campos en cada línea)',
     N'TODO EL DAT|0|5||10 DAT486_{AAAAMMDD}.txt', @dtx;
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT x.p, CASE WHEN x.e = x.o OR (x.e IS NULL AND x.o IS NULL) THEN 1 ELSE 0 END, CONCAT(N'esperado=[', x.e, N'] obtenido=[', x.o, N']')
FROM (SELECT N'SCBSDOS: DMCURBAL' AS p, CAST(N'000000001234.50' AS NVARCHAR(4000)) AS e, CAST(pru.fn_campo(@lin, 'DMCURBAL') AS NVARCHAR(4000)) AS o) x;
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT x.p, CASE WHEN x.e = x.o OR (x.e IS NULL AND x.o IS NULL) THEN 1 ELSE 0 END, CONCAT(N'esperado=[', x.e, N'] obtenido=[', x.o, N']')
FROM (SELECT N'SCBSDOS: DMZIP y DMSTATE' AS p, CAST(N'06600|CDMX' AS NVARCHAR(4000)) AS e, CAST(CONCAT(pru.fn_campo(@lin, 'DMZIP'), '|', pru.fn_campo(@lin, 'DMSTATE')) AS NVARCHAR(4000)) AS o) x;
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT x.p, CASE WHEN x.e = x.o OR (x.e IS NULL AND x.o IS NULL) THEN 1 ELSE 0 END, CONCAT(N'esperado=[', x.e, N'] obtenido=[', x.o, N']')
FROM (SELECT N'SCBSDOS: U1ASIGDTE MMDDAAAA' AS p, CAST(N'11022026' AS NVARCHAR(4000)) AS e, CAST(pru.fn_campo(@lin, 'U1ASIGDTE') AS NVARCHAR(4000)) AS o) x;
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT x.p, CASE WHEN x.e = x.o OR (x.e IS NULL AND x.o IS NULL) THEN 1 ELSE 0 END, CONCAT(N'esperado=[', x.e, N'] obtenido=[', x.o, N']')
FROM (SELECT N'SCBSDOS: U1FTECAR y DMCOMPANY' AS p, CAST(N'BANCO BAJIO|486' AS NVARCHAR(4000)) AS e, CAST(CONCAT(pru.fn_campo(@lin, 'U1FTECAR'), '|', pru.fn_campo(@lin, 'DMCOMPANY')) AS NVARCHAR(4000)) AS o) x;
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT x.p, CASE WHEN x.e = x.o OR (x.e IS NULL AND x.o IS NULL) THEN 1 ELSE 0 END, CONCAT(N'esperado=[', x.e, N'] obtenido=[', x.o, N']')
FROM (SELECT N'SCBSDOS: U1MINASIG con signo' AS p, CAST(N'000000000400.00' AS NVARCHAR(4000)) AS e, CAST(pru.fn_campo(@lin, 'U1MINASIG') AS NVARCHAR(4000)) AS o) x;
GO

/* ---------------------------------------------------------------------
   ETIQUETAS (cargador de listas folio + etiqueta: cfg.sp_etiqueta_cargar; la lista TOP ya no va al SCBSDOS)
   --------------------------------------------------------------------- */
DECLARE @r TABLE (TIPO VARCHAR(20), MODO VARCHAR(10), LEIDOS INT, CARGADOS INT, SIN_DATO INT, REPETIDOS INT, NO_DAT INT);
INSERT INTO @r EXEC cfg.sp_etiqueta_cargar '486', 'TOP', '/datos/etiquetas/TOP.csv', 'REEMPLAZAR', 'FOLIO', '';
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT x.p, CASE WHEN x.e = x.o THEN 1 ELSE 0 END, CONCAT(N'esperado=[', x.e, N'] obtenido=[', x.o, N']')
FROM (SELECT N'TOP: leídos|cargados|sin dato|repetidos|fuera del DAT' AS p, N'5|3|1|1|1' AS e,
             (SELECT CONCAT(LEIDOS, '|', CARGADOS, '|', SIN_DATO, '|', REPETIDOS, '|', NO_DAT) FROM @r) AS o) x;

/* ETIQUETA6 (19/11): REE sale de la base maestra y la lista TOP ya no llega al SCBSDOS */
DECLARE @id INT = (SELECT MAX(ID_CORRIDA) FROM ops.CORRIDA WHERE PROCESO = 'ASIG' AND ESTATUS = 'OK'), @e6 NVARCHAR(400), @o6 NVARCHAR(400);
EXEC ops.sp_generar_salida @id, 'SCBSDOS';
SET @o6 = CONCAT(
    (SELECT STRING_AGG(CONCAT(SEGMENTO2, ':', RIESGO), ',') WITHIN GROUP (ORDER BY SEGMENTO2, RIESGO) FROM dat.DAT_486 WHERE ETIQUETA6 = 'REE'), '|',
    (SELECT COUNT(*) FROM dat.DAT_486 WHERE NULLIF(ETIQUETA6, '') IS NOT NULL AND ETIQUETA6 <> 'REE'), '|',
    (SELECT COUNT(*) FROM ops.SALIDA_LINEA s JOIN dat.DAT_486 d ON s.LINEA LIKE N'____' + d.CUENTA2 + N' %'
     WHERE s.ID_CORRIDA = @id AND s.ARCHIVO = 'SCBSDOS' AND d.ETIQUETA6 = 'REE' AND pru.fn_campo(s.LINEA, 'U1EXT2') = 'REE'), '|',
    (SELECT COUNT(*) FROM ops.SALIDA_LINEA WHERE ID_CORRIDA = @id AND ARCHIVO = 'SCBSDOS' AND ISNULL(pru.fn_campo(LINEA, 'U1EXT2'), '') NOT IN ('', 'REE')), '|',
    (SELECT STRING_AGG(CONCAT(b.TIPO, ':', d.RIESGO, ':', b.SEG), ',') FROM ops.ETIQUETA6_BLANQUEO b JOIN dat.DAT_486 d ON d.RIESGO = b.CUENTA WHERE b.ID_CORRIDA = @id));
/* TDC 1000000001 llega elegible en la base, pero su tramo de los saldos (VEN4) ya no es elegible: el blanqueo por tramo (26/11) le quita el REE */
SET @e6 = N'CONSUMO:20000001|0|1|0|TRAMO:1000000001:VEN4';
EXEC pru.sp_igual N'ETIQUETA6: REE por la base maestra (APLICA PLAN DE PAGOS / APLICA RESTRUCTURA, sin acentos ni mayúsculas) y en U1EXT2; la lista TOP ya no entra; blanqueo por tramo en la asignación', @e6, @o6;

EXEC cfg.sp_etiqueta_baja '486', 'TOP', '100003';
EXEC cfg.sp_etiqueta_alta '486', 'TOP', '486-100002', 'REE';
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT x.p, CASE WHEN x.e = x.o THEN 1 ELSE 0 END, CONCAT(N'esperado=[', x.e, N'] obtenido=[', x.o, N']')
FROM (SELECT N'TOP: baja y alta sueltas' AS p, N'486-100001,486-100002,486-999999' AS e,
             (SELECT STRING_AGG(LLAVE, ',') WITHIN GROUP (ORDER BY LLAVE) FROM cfg.ETIQUETA WHERE TIPO = 'TOP' AND ACTIVO = 1) AS o) x;
GO

/* ---------------------------------------------------------------------
   ACTUALIZACIÓN: saldos, pagos y retiros
   --------------------------------------------------------------------- */
/* Para estructura.prg (REE): TDC con tramo 60-89 y Consumo personal 90+ con REE previo */
UPDATE dat.DAT_486 SET TRAMO = '60-89', REE = NULL WHERE RIESGO = '1000000003';
UPDATE dat.DAT_486 SET REE = 'X' WHERE RIESGO = '20000001';
DECLARE @id INT;
BEGIN TRY
    EXEC ops.sp_actualizacion_486 @fecha = '2026-11-03', @aplicar_retiro = 1, @id_corrida = @id OUTPUT;
    INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT N'Actualización termina OK', ISNULL(1, 0), CAST(NULL AS NVARCHAR(4000));
END TRY
BEGIN CATCH
    INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT N'Actualización termina OK', ISNULL(0, 0), CAST(ERROR_MESSAGE() AS NVARCHAR(4000));
END CATCH;
SET @id = (SELECT MAX(ID_CORRIDA) FROM ops.CORRIDA WHERE PROCESO = 'ACT');

INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT N'ACT: no hay alerta de pagos T-1 (sí vienen pagos de ayer)', ISNULL(CASE WHEN NOT EXISTS (SELECT 1 FROM ops.BITACORA WHERE ID_CORRIDA = @id AND PASO = 'PAGOS_T1') THEN 1 ELSE 0 END, 0), CAST(NULL AS NVARCHAR(4000));
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT N'ACT: saldo de cuenta que no está en el DAT va a rechazos', ISNULL(CASE WHEN EXISTS (SELECT 1 FROM ops.RECHAZO WHERE ID_CORRIDA = @id AND ORIGEN = 'SALDOS_TDC' AND MOTIVO LIKE N'%DAT%') THEN 1 ELSE 0 END, 0), CAST(NULL AS NVARCHAR(4000));
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT x.p, CASE WHEN x.e = x.o OR (x.e IS NULL AND x.o IS NULL) THEN 1 ELSE 0 END, CONCAT(N'esperado=[', x.e, N'] obtenido=[', x.o, N']')
FROM (SELECT N'ACT: devoluciones (T1 NORM, C3 tramo 0, C4 saldo 0, C5 DAT en 0)' AS p, CAST(N'1000000001,20000003,20000004,20000005' AS NVARCHAR(4000)) AS e, CAST((SELECT STRING_AGG(CUENTA, ',') WITHIN GROUP (ORDER BY CUENTA) FROM ops.DEVOLUCION WHERE ID_CORRIDA = @id) AS NVARCHAR(4000)) AS o) x;
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT x.p, CASE WHEN x.e = x.o OR (x.e IS NULL AND x.o IS NULL) THEN 1 ELSE 0 END, CONCAT(N'esperado=[', x.e, N'] obtenido=[', x.o, N']')
FROM (SELECT N'ACT: Consumo actualizado (saldo con miles, vencido, PVS)' AS p, CAST(N'12345.67|2000.00|120|90+' AS NVARCHAR(4000)) AS e, CAST((SELECT CONCAT(SDO_ACT, '|', SDO_VDO, '|', PVS, '|', SEG) FROM dat.DAT_486 WHERE RIESGO = '20000001') AS NVARCHAR(4000)) AS o) x;
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT x.p, CASE WHEN x.e = x.o OR (x.e IS NULL AND x.o IS NULL) THEN 1 ELSE 0 END, CONCAT(N'esperado=[', x.e, N'] obtenido=[', x.o, N']')
FROM (SELECT N'ACT: TDC actualiza saldo y conserva SDO_VDO (el archivo no lo trae)' AS p, CAST(N'900.50|750.00|VEN4' AS NVARCHAR(4000)) AS e, CAST((SELECT CONCAT(SDO_ACT, '|', SDO_VDO, '|', SEG) FROM dat.DAT_486 WHERE RIESGO = '1000000003') AS NVARCHAR(4000)) AS o) x;
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT x.p, CASE WHEN x.e = x.o OR (x.e IS NULL AND x.o IS NULL) THEN 1 ELSE 0 END, CONCAT(N'esperado=[', x.e, N'] obtenido=[', x.o, N']')
FROM (SELECT N'ACT: script DMCURBAL' AS p, CAST(N'update RCVRY.delqmst set DMCURBAL=''000000012345.67'' ,dmbphone=''90+'' Where dmacctg=''1'' And dmacct=''486-102'';' AS NVARCHAR(4000)) AS e, CAST((SELECT SENTENCIA FROM ops.CYBER_SCRIPT WHERE ID_CORRIDA = @id AND SCRIPT = 'ACT_SALDOS' AND SENTENCIA LIKE N'%486-102''%') AS NVARCHAR(4000)) AS o) x;
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT x.p, CASE WHEN x.e = x.o OR (x.e IS NULL AND x.o IS NULL) THEN 1 ELSE 0 END, CONCAT(N'esperado=[', x.e, N'] obtenido=[', x.o, N']')
FROM (SELECT N'ACT: dmamtdlq solo para quien trae vencido (3 + commit + exit)' AS p, CAST(N'5' AS NVARCHAR(4000)) AS e, CAST((SELECT CAST(COUNT(*) AS NVARCHAR(10)) FROM ops.CYBER_SCRIPT WHERE ID_CORRIDA = @id AND SCRIPT = 'ACT_VENCIDO') AS NVARCHAR(4000)) AS o) x;
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT x.p, CASE WHEN x.e = x.o OR (x.e IS NULL AND x.o IS NULL) THEN 1 ELSE 0 END, CONCAT(N'esperado=[', x.e, N'] obtenido=[', x.o, N']')
FROM (SELECT N'ACT: cada script termina en commit y exit' AS p, CAST(N'commit;|exit;' AS NVARCHAR(4000)) AS e, CAST((SELECT STRING_AGG(SENTENCIA, '|') WITHIN GROUP (ORDER BY NUM) FROM (SELECT TOP (2) SENTENCIA, NUM FROM ops.CYBER_SCRIPT
      WHERE ID_CORRIDA = @id AND SCRIPT = 'ACT_PAGMIN' ORDER BY NUM DESC) x) AS NVARCHAR(4000)) AS o) x;
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT x.p, CASE WHEN x.e = x.o THEN 1 ELSE 0 END, CONCAT(N'esperado=[', x.e, N'] obtenido=[', x.o, N']')
FROM (SELECT N'ACT: PVS y REE por script (ACT_PVS_REE) y sin SCBSDOS' AS p,
             N'update RCVRY.uda1 set u1arcod1=''120'' ,u1arcod3=''' + ISNULL((SELECT LTRIM(RTRIM(REE)) FROM dat.DAT_486 WHERE CUENTA2 = '486-102'), '') + N''' Where u1acct=''486-102'';|commit;|exit;|1|0' AS e,
             CONCAT((SELECT SENTENCIA FROM ops.CYBER_SCRIPT WHERE ID_CORRIDA = @id AND SCRIPT = 'ACT_PVS_REE' AND SENTENCIA LIKE N'%''486-102''%'), '|',
                    (SELECT STRING_AGG(SENTENCIA, '|') WITHIN GROUP (ORDER BY NUM) FROM (SELECT TOP (2) SENTENCIA, NUM FROM ops.CYBER_SCRIPT
                     WHERE ID_CORRIDA = @id AND SCRIPT = 'ACT_PVS_REE' ORDER BY NUM DESC) z), '|',
                    CASE WHEN (SELECT COUNT(*) FROM ops.CYBER_SCRIPT WHERE ID_CORRIDA = @id AND SCRIPT = 'ACT_PVS_REE') - 2
                              = (SELECT COUNT(*) FROM dat.DAT_486 WHERE CUENTA2 IS NOT NULL) THEN 1 ELSE 0 END, '|',
                    (SELECT COUNT(*) FROM ops.SALIDA_LINEA WHERE ID_CORRIDA = @id AND ARCHIVO = 'SCBSDOS_ACT')) AS o) x;
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT x.p, CASE WHEN x.e = x.o OR (x.e IS NULL AND x.o IS NULL) THEN 1 ELSE 0 END, CONCAT(N'esperado=[', x.e, N'] obtenido=[', x.o, N']')
FROM (SELECT N'ACT: se arriban todos los pagos (iguales van los dos; crédito sin cruce va tal cual)' AS p, CAST(N'29999999:10.00,486-100001:500.00,486-100001:500.00,486-102:1000.00' AS NVARCHAR(4000)) AS e, CAST((SELECT STRING_AGG(CONCAT(ISNULL(CUENTA2, CUENTA), ':', IMPORTE), ',') WITHIN GROUP (ORDER BY ISNULL(CUENTA2, CUENTA), ID) FROM dat.PAGO_ARRIBADO WHERE ID_CORRIDA = @id) AS NVARCHAR(4000)) AS o) x;
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT x.p, CASE WHEN x.e = x.o THEN 1 ELSE 0 END, CONCAT(N'esperado=[', x.e, N'] obtenido=[', x.o, N']')
FROM (SELECT N'SCBPAG: 4 líneas de 104' AS p, N'4|0' AS e,
             CONCAT((SELECT COUNT(*) FROM ops.SALIDA_LINEA WHERE ID_CORRIDA = @id AND ARCHIVO = 'SCBPAG'), '|',
                    (SELECT COUNT(*) FROM ops.SALIDA_LINEA WHERE ID_CORRIDA = @id AND ARCHIVO = 'SCBPAG' AND DATALENGTH(LINEA) / 2 <> 104)) AS o) x;
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT x.p, CASE WHEN x.e = x.o THEN 1 ELSE 0 END, CONCAT(N'esperado=[', x.e, N'] obtenido=[', x.o, N']')
FROM (SELECT N'SCBPAG: línea completa por CUENTA2 (486-folio)' AS p,
             CONCAT(N'5001', LEFT(N'486-102' + SPACE(25), 25), N'11022026', N'000000001000.00', N'pbank ', N'SERTEC  ', N'11032026', LEFT(N'PAGO' + SPACE(15), 15), N'000000001000.00') AS e,
             (SELECT LINEA FROM ops.SALIDA_LINEA WHERE ID_CORRIDA = @id AND ARCHIVO = 'SCBPAG' AND LINEA LIKE N'5001486-102 %') AS o) x;
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT x.p, CASE WHEN x.e = x.o OR (x.e IS NULL AND x.o IS NULL) THEN 1 ELSE 0 END, CONCAT(N'esperado=[', x.e, N'] obtenido=[', x.o, N']')
FROM (SELECT N'ACT: REE (estructura.prg): TDC 60-89 = REEST, personal 90+ vacío' AS p, CAST(N'REEST|' AS NVARCHAR(4000)) AS e,
             CAST(CONCAT((SELECT REE FROM dat.DAT_486 WHERE RIESGO = '1000000003'), '|', (SELECT REE FROM dat.DAT_486 WHERE RIESGO = '20000001')) AS NVARCHAR(4000)) AS o) x;
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT x.p, CASE WHEN x.e = x.o OR (x.e IS NULL AND x.o IS NULL) THEN 1 ELSE 0 END, CONCAT(N'esperado=[', x.e, N'] obtenido=[', x.o, N']')
FROM (SELECT N'ACT: DAT después del retiro' AS p, CAST(N'4' AS NVARCHAR(4000)) AS e, CAST((SELECT CAST(COUNT(*) AS NVARCHAR(10)) FROM dat.DAT_486) AS NVARCHAR(4000)) AS o) x;
GO

/* Segunda actualización con los mismos pagos: no se duplican */
DECLARE @id INT;
BEGIN TRY
    EXEC ops.sp_actualizacion_486 @fecha = '2026-11-03', @id_corrida = @id OUTPUT;
END TRY
BEGIN CATCH
    INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT N'Segunda actualización termina OK', ISNULL(0, 0), CAST(ERROR_MESSAGE() AS NVARCHAR(4000));
END CATCH;
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT N'ACT 2: pagos de cuentas retiradas se cruzan con el histórico',
       CASE WHEN EXISTS (SELECT 1 FROM ops.BITACORA WHERE ID_CORRIDA = (SELECT MAX(ID_CORRIDA) FROM ops.CORRIDA WHERE PROCESO = 'ACT')
                         AND PASO = 'ACT PAGOS' AND MENSAJE LIKE N'%de cuentas retiradas (histórico): 2 %') THEN 1 ELSE 0 END,
       (SELECT TOP (1) MENSAJE FROM ops.BITACORA WHERE PASO = 'ACT PAGOS' ORDER BY ID DESC);
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT x.p, CASE WHEN x.e = x.o OR (x.e IS NULL AND x.o IS NULL) THEN 1 ELSE 0 END, CONCAT(N'esperado=[', x.e, N'] obtenido=[', x.o, N']')
FROM (SELECT N'ACT 2: pagos ya arribados no se repiten' AS p, CAST(N'4|0' AS NVARCHAR(4000)) AS e, CAST(CONCAT((SELECT COUNT(*) FROM dat.PAGO_ARRIBADO), '|', (SELECT COUNT(*) FROM ops.SALIDA_LINEA WHERE ID_CORRIDA = @id AND ARCHIVO = 'SCBPAG')) AS NVARCHAR(4000)) AS o) x;
/* DAT TXT de la actualización: todo el DAT; de los TXT del DAT solo se guardan las líneas de la última corrida de cada uno */
DECLARE @ndt2 INT = (SELECT COUNT(*) FROM ops.SALIDA_LINEA WHERE ID_CORRIDA = @id AND ARCHIVO = 'DAT_TXT_ACT');
DECLARE @dtx2 NVARCHAR(400) = CONCAT(CASE WHEN @ndt2 > 0 AND @ndt2 = (SELECT COUNT(*) FROM dat.DAT_486) THEN 'TODO EL DAT' ELSE CONCAT(@ndt2, ' de ', (SELECT COUNT(*) FROM dat.DAT_486)) END, '|',
            (SELECT COUNT(DISTINCT ID_CORRIDA) FROM ops.SALIDA_LINEA WHERE ARCHIVO = 'DAT_TXT_ACT'), '|',
            (SELECT COUNT(DISTINCT ID_CORRIDA) FROM ops.SALIDA_LINEA WHERE ARCHIVO = 'DAT_TXT_ASIG'));
EXEC pru.sp_igual N'DAT TXT: al terminar la actualización queda el DAT completo; de cada TXT del DAT solo se guarda la última corrida',
     N'TODO EL DAT|1|1', @dtx2;
GO

/* Pagos negativos: la actualización se cancela */
UPDATE cfg.ARCHIVO SET RUTA = '/datos/act_neg/' WHERE CLIENTE = '486' AND PROCESO = 'ACT';
DECLARE @id INT;
BEGIN TRY
    EXEC ops.sp_actualizacion_486 @fecha = '2026-11-03', @id_corrida = @id OUTPUT;
END TRY
BEGIN CATCH
    INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT N'Pagos negativos: la actualización sigue', 0, ERROR_MESSAGE();
END CATCH;
SET @id = (SELECT MAX(ID_CORRIDA) FROM ops.CORRIDA WHERE PROCESO = 'ACT');
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT x.p, CASE WHEN x.e = x.o THEN 1 ELSE 0 END, CONCAT(N'esperado=[', x.e, N'] obtenido=[', x.o, N']')
FROM (SELECT N'Pagos negativos: no se arriban, quedan en rechazos y se avisa al equipo de asignaciones' AS p, N'OK|1|0|4|1' AS e,
             CONCAT((SELECT ESTATUS FROM ops.CORRIDA WHERE ID_CORRIDA = @id), '|',
                    (SELECT COUNT(*) FROM ops.RECHAZO WHERE ID_CORRIDA = @id AND ORIGEN = 'PAGOS_NEGATIVOS'), '|',
                    (SELECT COUNT(*) FROM ops.SALIDA_LINEA WHERE ID_CORRIDA = @id AND ARCHIVO = 'SCBPAG'), '|',
                    (SELECT COUNT(*) FROM dat.PAGO_ARRIBADO), '|',
                    (SELECT COUNT(*) FROM mail.ENVIO WHERE ID_CORRIDA = @id AND PLANTILLA = 'PAGOS_NEGATIVOS_486')) AS o) x;
DECLARE @pn TABLE (PARA NVARCHAR(MAX), CC NVARCHAR(MAX), CCO NVARCHAR(MAX), ASUNTO NVARCHAR(255), CUERPO_HTML NVARCHAR(MAX), ADJUNTOS NVARCHAR(MAX));
INSERT INTO @pn EXEC mail.sp_enviar @plantilla = 'PAGOS_NEGATIVOS_486', @valores = N'{"REGISTROS":"1","DETALLE":"x"}', @solo_prueba = 1;
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT N'Pagos negativos: el correo va al equipo de asignaciones',
       CASE WHEN PARA = N'asig.486.cdmx@sertec.com.mx' AND CCO LIKE N'%asignaciones3@sertec.com.mx%' THEN 1 ELSE 0 END, CONCAT(PARA, ' | ', CCO) FROM @pn;
GO

/* ---------------------------------------------------------------------
   RETIRO POR SOLICITUD (folio o riesgo)
   DAT en este punto: 486-102 (riesgo 20000001), 486-100003 (1000000003),
   486-100004 (1000000004) y 486-500, al que se le pone riesgo 100004 para
   probar el caso ambiguo (riesgo de una cuenta = folio de otra).
   --------------------------------------------------------------------- */
UPDATE dat.DAT_486 SET RIESGO = '100004' WHERE CUENTA2 = '486-500';
DECLARE @v NVARCHAR(MAX) = N'486-100003, 1000000004
777777;486-100003, 100004';
DECLARE @t TABLE (ID INT IDENTITY(1,1), VALOR NVARCHAR(200), TIPO VARCHAR(10), RESULTADO VARCHAR(20), CUENTA2 VARCHAR(28), FOLIO VARCHAR(10), SEGMENTO2 VARCHAR(20), SDO_ACT DECIMAL(18,2));
INSERT INTO @t (VALOR, TIPO, RESULTADO, CUENTA2, FOLIO, SEGMENTO2, SDO_ACT) EXEC ops.sp_retiro_solicitud @valores = @v;
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT x.p, CASE WHEN x.e = x.o THEN 1 ELSE 0 END, CONCAT(N'esperado=[', x.e, N'] obtenido=[', x.o, N']')
FROM (SELECT N'RET: vista previa (folio, riesgo, no existe, repetido, ambiguo)' AS p,
             N'486-100003:FOLIO:A RETIRAR:486-100003|1000000004:RIESGO:A RETIRAR:486-100004|777777::NO ESTA EN EL DAT:|486-100003:FOLIO:REPETIDO:486-100003|100004::AMBIGUO:|4' AS e,
             CONCAT((SELECT STRING_AGG(CONCAT(VALOR, ':', TIPO, ':', RESULTADO, ':', CUENTA2), '|') WITHIN GROUP (ORDER BY ID) FROM @t), '|',
                    (SELECT COUNT(*) FROM dat.DAT_486)) AS o) x;

DECLARE @id INT;
BEGIN TRY
    EXEC ops.sp_retiro_solicitud @valores = @v, @motivo = N'SOLICITUD DE PRUEBA', @confirmar = 1, @id_corrida = @id OUTPUT;
END TRY
BEGIN CATCH
    INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT N'RET: retiro por solicitud termina OK', 0, ERROR_MESSAGE();
END CATCH;
SET @id = (SELECT MAX(ID_CORRIDA) FROM ops.CORRIDA WHERE PROCESO = 'RET');
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT x.p, CASE WHEN x.e = x.o THEN 1 ELSE 0 END, CONCAT(N'esperado=[', x.e, N'] obtenido=[', x.o, N']')
FROM (SELECT N'RET: retira 2, rechaza 3, archivos de retiro y script de CYBER' AS p, N'OK|2|3|2|4|B,B' AS e,
             CONCAT((SELECT ESTATUS FROM ops.CORRIDA WHERE ID_CORRIDA = @id), '|',
                    (SELECT COUNT(*) FROM dat.DAT_486), '|',
                    (SELECT COUNT(*) FROM ops.RECHAZO WHERE ID_CORRIDA = @id AND ORIGEN = 'RETIRO_SOLICITUD'), '|',
                    (SELECT COUNT(*) FROM ops.SALIDA_LINEA WHERE ID_CORRIDA = @id AND ARCHIVO = 'GESCAR_RETIRO'), '|',
                    (SELECT COUNT(*) FROM ops.CYBER_SCRIPT WHERE ID_CORRIDA = @id AND SCRIPT = 'RETIRO'), '|',
                    (SELECT STRING_AGG(ESTATUS, ',') FROM dat.HISTORIA_FOLIO WHERE ID_CORRIDA_BAJA = @id)) AS o) x;
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT x.p, CASE WHEN x.e = x.o THEN 1 ELSE 0 END, CONCAT(N'esperado=[', x.e, N'] obtenido=[', x.o, N']')
FROM (SELECT N'RET: lista de folios para operación (FOLIO,CUENTA2,MOTIVO)' AS p, N'100003,486-100003,SOLICITUD DE PRUEBA' AS e,
             (SELECT LINEA FROM ops.SALIDA_LINEA WHERE ID_CORRIDA = @id AND ARCHIVO = 'RETIROS' AND NUM = 1) AS o) x;

BEGIN TRY
    EXEC ops.sp_revertir_corrida @id, 1;
END TRY
BEGIN CATCH
    INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT N'RET: retroceso', 0, ERROR_MESSAGE();
END CATCH;
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT x.p, CASE WHEN x.e = x.o THEN 1 ELSE 0 END, CONCAT(N'esperado=[', x.e, N'] obtenido=[', x.o, N']')
FROM (SELECT N'RET: retroceso devuelve las cuentas al DAT' AS p, N'4|A,A' AS e,
             CONCAT((SELECT COUNT(*) FROM dat.DAT_486), '|',
                    (SELECT STRING_AGG(ESTATUS, ',') FROM dat.HISTORIA_FOLIO WHERE CUENTA IN ('1000000003', '1000000004'))) AS o) x;
GO

/* ---------------------------------------------------------------------
   PROCESOS MANUALES: etiquetado del DAT, mora, lista negra, blanqueo de
   status y avisos. DAT: 486-102 (20000001), 486-100003, 486-100004, 486-500.
   --------------------------------------------------------------------- */
DECLARE @t TABLE (ID INT IDENTITY(1,1), CAMPO SYSNAME, RESULTADO VARCHAR(30), REGISTROS INT);
INSERT INTO @t (CAMPO, RESULTADO, REGISTROS) EXEC ops.sp_etiquetar_campo @campo = 'saldo1', @archivo = N'/datos/etiquetas/ETIQUETA_SALDO1.csv', @codepage = '';
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT x.p, CASE WHEN x.e = x.o THEN 1 ELSE 0 END, CONCAT(N'esperado=[', x.e, N'] obtenido=[', x.o, N']')
FROM (SELECT N'ETI: vista previa del etiquetado de un campo (FOLIO,ETIQUETA)' AS p,
             N'SALDO1:A ACTUALIZAR:1|SALDO1:IMPORTE INVALIDO:1|SALDO1:NO ESTA EN EL DAT:1|SALDO1:SIN ETIQUETA:1' AS e,
             (SELECT STRING_AGG(CONCAT(CAMPO, ':', RESULTADO, ':', REGISTROS), '|') WITHIN GROUP (ORDER BY ID) FROM @t) AS o) x;
DECLARE @id INT, @err NVARCHAR(4000);
BEGIN TRY
    EXEC ops.sp_etiquetar_campo @campo = 'SALDO1', @archivo = N'/datos/etiquetas/ETIQUETA_SALDO1.csv', @codepage = '', @confirmar = 1, @id_corrida = @id OUTPUT;
END TRY
BEGIN CATCH
    INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT N'ETI: etiquetado termina OK', 0, ERROR_MESSAGE();
END CATCH;
SET @id = (SELECT MAX(ID_CORRIDA) FROM ops.CORRIDA WHERE PROCESO = 'ETI');
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT x.p, CASE WHEN x.e = x.o THEN 1 ELSE 0 END, CONCAT(N'esperado=[', x.e, N'] obtenido=[', x.o, N']')
FROM (SELECT N'ETI: SALDO1 etiquetado por folio, rechazos y SCBSDOS' AS p, N'OK|1500.00|3|1' AS e,
             CONCAT((SELECT ESTATUS FROM ops.CORRIDA WHERE ID_CORRIDA = @id), '|',
                    (SELECT SALDO1 FROM dat.DAT_486 WHERE RIESGO = '20000001'), '|',
                    (SELECT COUNT(*) FROM ops.RECHAZO WHERE ID_CORRIDA = @id AND ORIGEN = 'ETIQUETADO_DAT'), '|',
                    CASE WHEN (SELECT COUNT(*) FROM ops.SALIDA_LINEA WHERE ID_CORRIDA = @id AND ARCHIVO = 'SCBSDOS_ETI') > 0 THEN 1 ELSE 0 END) AS o) x;

/* Nombre de Operación: MORA -> ETIQUETA1; '-' deja en blanco; folio repetido se rechaza */
SET @id = NULL;
DELETE FROM @t;
BEGIN TRY
    INSERT INTO @t (CAMPO, RESULTADO, REGISTROS)
    EXEC ops.sp_etiquetar_campo @campo = 'MORA', @archivo = N'/datos/etiquetas/ETIQUETA_MORA.csv', @codepage = '', @confirmar = 1, @id_corrida = @id OUTPUT;
END TRY
BEGIN CATCH
    INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT N'ETI: etiquetado por alias termina OK', 0, ERROR_MESSAGE();
END CATCH;
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT x.p, CASE WHEN x.e = x.o THEN 1 ELSE 0 END, CONCAT(N'esperado=[', x.e, N'] obtenido=[', x.o, N']')
FROM (SELECT N'ETI: alias MORA -> ETIQUETA1, blanco con ''-'', repetidos y sin folio' AS p,
             N'ETIQUETA1:A ACTUALIZAR:2|ETIQUETA1:FOLIO REPETIDO:2|ETIQUETA1:SIN FOLIO:1|MORA 2|[]' AS e,
             CONCAT((SELECT STRING_AGG(CONCAT(CAMPO, ':', RESULTADO, ':', REGISTROS), '|') WITHIN GROUP (ORDER BY ID) FROM @t), '|',
                    (SELECT ETIQUETA1 FROM dat.DAT_486 WHERE RIESGO = '1000000003'), '|',
                    (SELECT CONCAT('[', ETIQUETA1, ']') FROM dat.DAT_486 WHERE RIESGO = '20000001')) AS o) x;

/* Campos no permitidos y TOP */
BEGIN TRY
    EXEC ops.sp_etiquetar_campo @campo = 'FOLIO', @archivo = N'/datos/etiquetas/ETIQUETA_MORA.csv', @codepage = '';
    SET @err = N'no falló';
END TRY
BEGIN CATCH SET @err = CAST(ERROR_NUMBER() AS NVARCHAR(10)); END CATCH;
BEGIN TRY
    EXEC ops.sp_etiquetar_campo @campo = 'ETIQUETA6', @archivo = N'/datos/etiquetas/ETIQUETA_MORA.csv', @codepage = '';
    SET @err = @err + N'|no falló';
END TRY
BEGIN CATCH SET @err = @err + N'|' + CAST(ERROR_NUMBER() AS NVARCHAR(10)); END CATCH;
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT N'ETI: rechaza campos fuera de ETIQUETADO_CAMPOS y TOP', CASE WHEN @err = N'50602|50605' THEN 1 ELSE 0 END, @err;

/* Candado de Excel: cuentas en notación científica */
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE)
SELECT N'ASIG: detecta notación científica de Excel', CASE WHEN x.o = N'1|0|0|3' THEN 1 ELSE 0 END, x.o
FROM (SELECT CONCAT(CASE WHEN '1.23457E+15' LIKE '%[0-9][Ee][+-][0-9]%' THEN 1 ELSE 0 END, '|',
                    CASE WHEN '5512345678901234' LIKE '%[0-9][Ee][+-][0-9]%' THEN 1 ELSE 0 END, '|',
                    CASE WHEN 'XAXX010101E00' LIKE '%[0-9][Ee][+-][0-9]%' THEN 1 ELSE 0 END, '|',
                    (SELECT COUNT(*) FROM cfg.REGLA WHERE CLIENTE = '486' AND CODIGO LIKE '%NOTACION_CIENTIFICA' AND ACCION = 'CANCELAR')) AS o) x;
GO

/* eti486 ya no se usa: aunque exista una etiqueta ETI486, DMPHONE sale de la ETIQUETA1 que llegó */
INSERT INTO cfg.ETIQUETA (CLIENTE, TIPO, LLAVE, VALOR) VALUES ('486', 'ETI486', '486-102', 'MORA 3');
DECLARE @id INT;
EXEC ops.sp_regenerar_scbsdos @motivo = N'Prueba de SCBSDOS fuera de proceso', @id_corrida = @id OUTPUT;
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT x.p, CASE WHEN x.e = x.o OR (x.e IS NULL AND x.o IS NULL) THEN 1 ELSE 0 END, CONCAT(N'esperado=[', x.e, N'] obtenido=[', x.o, N']')
FROM (SELECT N'SCBSDOS: DMPHONE = ETIQUETA1 recibida (sin eti486)' AS p,
             CAST((SELECT ISNULL(ETIQUETA1, '') FROM dat.DAT_486 WHERE CUENTA2 = '486-102') AS NVARCHAR(4000)) AS e,
             CAST((SELECT pru.fn_campo(LINEA, 'DMPHONE') FROM ops.SALIDA_LINEA WHERE ID_CORRIDA = @id AND ARCHIVO = 'SCBSDOS_ETI' AND LINEA LIKE N'____486-102 %') AS NVARCHAR(4000)) AS o) x;
DELETE FROM cfg.ETIQUETA WHERE TIPO = 'ETI486';
GO

/* Lista negra (blacklist_486.prg) */
DECLARE @r TABLE (TIPO VARCHAR(20), LEIDOS INT, VALIDOS INT, NUEVOS INT, YA_EXISTIAN INT, NO_10 INT, DESACTIVADOS INT);
INSERT INTO @r EXEC cfg.sp_exclusion_cargar @tipo = 'TELEFONO', @archivo = N'/datos/exclusiones/BLACKLIST.csv', @req = 'REQ PRUEBA', @solicita = N'Operación', @codepage = '';
INSERT INTO @r EXEC cfg.sp_exclusion_cargar @tipo = 'TELEFONO', @archivo = N'/datos/exclusiones/BLACKLIST.csv', @req = 'REQ PRUEBA', @solicita = N'Operación', @codepage = '';
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT x.p, CASE WHEN x.e = x.o THEN 1 ELSE 0 END, CONCAT(N'esperado=[', x.e, N'] obtenido=[', x.o, N']')
FROM (SELECT N'EXCLUSION: lista negra solo 10 dígitos, con REQ y sin duplicar' AS p, N'1:1:2,1:0:2|REQ PRUEBA' AS e,
             CONCAT((SELECT STRING_AGG(CONCAT(VALIDOS, ':', NUEVOS, ':', NO_10), ',') WITHIN GROUP (ORDER BY NUEVOS DESC) FROM @r), '|',
                    (SELECT REQ FROM cfg.EXCLUSION WHERE TIPO = 'TELEFONO' AND VALOR = '5512345678')) AS o) x;
/* Con TELEFONO, OS, FECHA y STATUS: vacío deja de excluir, X da de alta con su OS y fecha */
DELETE FROM @r;
INSERT INTO @r EXEC cfg.sp_exclusion_cargar @tipo = 'TELEFONO', @archivo = N'/datos/exclusiones/BLACKLIST_STATUS.csv', @solicita = N'Operación', @codepage = '';
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT x.p, CASE WHEN x.e = x.o THEN 1 ELSE 0 END, CONCAT(N'esperado=[', x.e, N'] obtenido=[', x.o, N']')
FROM (SELECT N'EXCLUSION: lista negra con STATUS (vacío desactiva, X da de alta con OS y fecha)' AS p, N'1:1:1|0|OS-51:2026-11-01:CARGA' AS e,
             CONCAT((SELECT CONCAT(VALIDOS, ':', NUEVOS, ':', DESACTIVADOS) FROM @r), '|',
                    (SELECT COUNT(*) FROM cfg.EXCLUSION WHERE TIPO = 'TELEFONO' AND VALOR = '5512345678' AND ACTIVO = 1), '|',
                    (SELECT CONCAT(REQ, ':', CAST(FE_ALTA AS DATE), ':', ORIGEN) FROM cfg.EXCLUSION WHERE TIPO = 'TELEFONO' AND VALOR = '5598765432' AND ACTIVO = 1)) AS o) x;
GO

/* Blanqueo de status (status.prg) sobre la asignación 2 (día 2: sí toca). Lo que baja de CYBER llega a stg.CYBER_STATUS */
INSERT INTO stg.CYBER_STATUS (CLIENTE, FOLIO, CUENTA, STATUS, ACCION, FECHA, PESO, DMSSNUM)
VALUES ('486', '100001', '486-100001', 'PP', 'CM', '01/11/2026', '1', '20000004'),
       ('486', '100003', '486-100003', 'NC', 'CM', '01/11/2026', '1', '3333XAXX010101000'),
       ('486', '500', '486-500', NULL, NULL, NULL, NULL, '20000009'),
       ('486', '102', '486-102', 'NC', 'CM', '01/11/2026', '1', '20000001'),
       ('307', '1', '307-1', 'NC', 'CM', '01/11/2026', '1', 'X'),
       ('486', '100004', '486-100004', NULL, 'RP', '01/11/2026', '1', '4444XAXX010101000');
EXEC ops.sp_blanqueo_status @id_corrida = 2;
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT x.p, CASE WHEN x.e = x.o THEN 1 ELSE 0 END, CONCAT(N'esperado=[', x.e, N'] obtenido=[', x.o, N']')
FROM (SELECT N'STATUS: blanquea nuevas/reasignadas salvo PP y sin status' AS p,
             N'486-100003,486-100004|4|100003,486-100003,NC,CM|NO ES NUEVA NI REASIGNADA EN LA CORRIDA,OTRO CLIENTE,SIN STATUS NI ACCION,STATUS QUE NO SE BLANQUEA' AS e,
             CONCAT((SELECT STRING_AGG(CUENTA, ',') WITHIN GROUP (ORDER BY CUENTA) FROM ops.STATUS_CYBER WHERE ID_CORRIDA = 2 AND BLANQUEA = 1), '|',
                    (SELECT COUNT(*) FROM ops.CYBER_SCRIPT WHERE ID_CORRIDA = 2 AND SCRIPT = 'BLANQUEO_STATUS'), '|',
                    (SELECT LINEA FROM ops.SALIDA_LINEA WHERE ID_CORRIDA = 2 AND ARCHIVO = 'BLANQUEO_LISTA' AND NUM = 1), '|',
                    (SELECT STRING_AGG(MOTIVO, ',') WITHIN GROUP (ORDER BY MOTIVO) FROM ops.STATUS_CYBER WHERE ID_CORRIDA = 2 AND MOTIVO IS NOT NULL)) AS o) x;
GO

INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT N'STATUS: la tabla de paso queda vacía', CASE WHEN NOT EXISTS (SELECT 1 FROM stg.CYBER_STATUS) THEN 1 ELSE 0 END, NULL;
GO

/* Correos nuevos (email.PRG): sin lo que baja de CYBER no se arman; con él, solo los que CYBER no tiene */
BEGIN TRY
    EXEC ops.sp_correos_nuevos @id_corrida = 2;
    INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) VALUES (N'CORREOS NUEVOS: sin datos de CYBER se detiene', 0, N'No se detuvo');
END TRY
BEGIN CATCH
    INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT N'CORREOS NUEVOS: sin datos de CYBER se detiene (50642)', CASE WHEN ERROR_NUMBER() = 50642 THEN 1 ELSE 0 END, ERROR_MESSAGE();
END CATCH;
INSERT INTO stg.CYBER_CORREO (CUENTA, CORREO) VALUES ('486-102', 'UNO@correo.com '), ('486-100004', 'otro@correo.com');
DECLARE @r TABLE (NUEVOS INT, YA_EN_CYBER INT);
INSERT INTO @r EXEC ops.sp_correos_nuevos @id_corrida = 2;
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT x.p, CASE WHEN x.e = x.o THEN 1 ELSE 0 END, CONCAT(N'esperado=[', x.e, N'] obtenido=[', x.o, N']')
FROM (SELECT N'CORREOS NUEVOS: INSERT en RCVRY.ADDRESS solo de lo que CYBER no tiene (formato email.sql)' AS p,
             N'1|1|3|INSERT INTO RCVRY.ADDRESS VALUES(''3333XAXX010101000'',''3'','''',''persona.tres@correo.com'','''','''','''','''','''',''A'','''',''1'',''486-100003'',TO_DATE(''02/11/26 |0' AS e,
             CONCAT((SELECT CONCAT(NUEVOS, '|', YA_EN_CYBER) FROM @r), '|',
                    (SELECT COUNT(*) FROM ops.CYBER_SCRIPT WHERE ID_CORRIDA = 2 AND SCRIPT = 'MAIL_INSERTA_NUEVOS'), '|',
                    (SELECT LEFT(SENTENCIA, 143) FROM ops.CYBER_SCRIPT WHERE ID_CORRIDA = 2 AND SCRIPT = 'MAIL_INSERTA_NUEVOS' AND NUM = 1), '|',
                    (SELECT COUNT(*) FROM stg.CYBER_CORREO)) AS o) x;
GO

/* Gescar de nuevas y reasignadas sin teléfono (ges486.prg). 19/11: de nuestros teléfonos; una cuenta cuyo único teléfono
   era de queja no tiene renglón en ops.TELEFONO y sale aquí. Lo que haya en stg.CYBER_TELEFONO ya no cuenta. */
INSERT INTO stg.CYBER_TELEFONO (CUENTA, LADA, TEL)
VALUES ('486-100001', '0155', '12345678'), ('486-100003', '045', '4771234567'), ('486-100003', '0155', '11111111'), ('486-102', '0155', '77777777');
DECLARE @tel_sin TABLE (CUENTA2 VARCHAR(28), AREA VARCHAR(10), TELEFONO VARCHAR(20), TIPOTEL CHAR(1), CAMPO_DAT VARCHAR(10), NUEVO BIT);
/* La primera cuenta nueva con teléfono se queda sin él (como si solo tuviera uno de queja) */
DECLARE @cta_sin VARCHAR(28) = (SELECT MIN(d.CUENTA2) FROM dat.HISTORIA_FOLIO d WHERE d.CLIENTE = '486' AND d.ID_CORRIDA_ALTA = 2
                                  AND EXISTS (SELECT 1 FROM ops.TELEFONO t WHERE t.ID_CORRIDA = 2 AND t.CUENTA2 = d.CUENTA2));
INSERT INTO @tel_sin SELECT CUENTA2, AREA, TELEFONO, TIPOTEL, CAMPO_DAT, NUEVO FROM ops.TELEFONO WHERE ID_CORRIDA = 2 AND CUENTA2 = @cta_sin;
DELETE FROM ops.TELEFONO WHERE ID_CORRIDA = 2 AND CUENTA2 = @cta_sin;
EXEC ops.sp_gescar_sin_telefono @id_corrida = 2;
DECLARE @esp_sin NVARCHAR(MAX) = (SELECT STRING_AGG(CAST(d.CUENTA2 AS NVARCHAR(MAX)), ',') WITHIN GROUP (ORDER BY d.CUENTA2) FROM dat.HISTORIA_FOLIO d
                                  WHERE d.CLIENTE = '486' AND d.ID_CORRIDA_ALTA = 2
                                    AND NOT EXISTS (SELECT 1 FROM ops.TELEFONO t WHERE t.ID_CORRIDA = 2 AND t.CUENTA2 = d.CUENTA2));
DECLARE @n_sin INT = (SELECT COUNT(*) FROM STRING_SPLIT(@esp_sin, ',')),
        @prim_sin NVARCHAR(28) = (SELECT TOP (1) d.CUENTA2 FROM dat.HISTORIA_FOLIO d WHERE d.CLIENTE = '486' AND d.ID_CORRIDA_ALTA = 2
                                    AND NOT EXISTS (SELECT 1 FROM ops.TELEFONO t WHERE t.ID_CORRIDA = 2 AND t.CUENTA2 = d.CUENTA2) ORDER BY d.CUENTA2);
INSERT INTO ops.TELEFONO (ID_CORRIDA, CUENTA2, AREA, TELEFONO, TIPOTEL, CAMPO_DAT, NUEVO) SELECT 2, CUENTA2, AREA, TELEFONO, TIPOTEL, CAMPO_DAT, NUEVO FROM @tel_sin;
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT x.p, CASE WHEN x.e = x.o THEN 1 ELSE 0 END, CONCAT(N'esperado=[', x.e, N'] obtenido=[', x.o, N']')
FROM (SELECT N'GESCAR sin teléfono: nuevas y reasignadas sin teléfono en nuestro archivo (119, zzasg), sin mirar CYBER' AS p,
             CONCAT(CASE WHEN @cta_sin IS NOT NULL AND CHARINDEX(@cta_sin, @esp_sin) > 0 THEN 1 ELSE 0 END, '|', @n_sin, '|0|2001', @prim_sin,
                    '|zzasg|CUENTA SIN NUMERO TELEFONICO|', @esp_sin) AS e,
             CONCAT('1|', (SELECT COUNT(*) FROM ops.SALIDA_LINEA WHERE ID_CORRIDA = 2 AND ARCHIVO = 'GESCAR_SINTEL'), '|',
                    (SELECT COUNT(*) FROM ops.SALIDA_LINEA WHERE ID_CORRIDA = 2 AND ARCHIVO = 'GESCAR_SINTEL' AND DATALENGTH(LINEA) / 2 <> 119), '|',
                    (SELECT CONCAT(RTRIM(LEFT(LINEA, 29)), '|', RTRIM(SUBSTRING(LINEA, 56, 8)), '|', RTRIM(SUBSTRING(LINEA, 64, 56)))
                     FROM ops.SALIDA_LINEA WHERE ID_CORRIDA = 2 AND ARCHIVO = 'GESCAR_SINTEL' AND NUM = 1), '|',
                    (SELECT STRING_AGG(SUBSTRING(RTRIM(LEFT(LINEA, 29)), 5, 25), ',') WITHIN GROUP (ORDER BY NUM) FROM ops.SALIDA_LINEA WHERE ID_CORRIDA = 2 AND ARCHIVO = 'GESCAR_SINTEL')) AS o) x;
GO

/* Correos del 486 (30/10): inicio de asignación automático y devolución única en dos copias */
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT N'CORREO: inicio de asignación al arrancar la corrida',
       CASE WHEN EXISTS (SELECT 1 FROM mail.ENVIO WHERE ID_CORRIDA = 2 AND PLANTILLA = 'INICIO_ASIG_486') THEN 1 ELSE 0 END, NULL;
DECLARE @m TABLE (PARA NVARCHAR(MAX), CC NVARCHAR(MAX), CCO NVARCHAR(MAX), ASUNTO NVARCHAR(255), CUERPO_HTML NVARCHAR(MAX), ADJUNTOS NVARCHAR(MAX));
INSERT INTO @m EXEC ops.sp_aviso_devolucion 3, N'C:\RETIROS_PAG_486_prueba.zip', 1;
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT x.p, CASE WHEN x.e = x.o THEN 1 ELSE 0 END, CONCAT(N'esperado=[', x.e, N'] obtenido=[', x.o, N']')
FROM (SELECT N'CORREO: devolución única, Operación con el ZIP y AEM en copia oculta sin él' AS p, N'2|1|1|1|1' AS e,
             CONCAT((SELECT COUNT(*) FROM @m WHERE ASUNTO LIKE N'Devolucion del cliente BANCO BAJIO%' AND CUERPO_HTML LIKE N'%(actualización)%'), '|',
                    (SELECT COUNT(*) FROM @m WHERE PARA LIKE N'%soluciones.486@sertec.com.mx%' AND ADJUNTOS = N'C:\RETIROS_PAG_486_prueba.zip' AND CCO NOT LIKE N'%aem.%'), '|',
                    (SELECT COUNT(*) FROM @m WHERE PARA IS NULL AND CC IS NULL AND CCO LIKE N'%aem.control1@sertec.com.mx%' AND ADJUNTOS IS NULL), '|',
                    (SELECT COUNT(*) FROM mail.PLANTILLA WHERE CODIGO IN ('INICIO_ASIG_486', 'CONFIRMACION_ASIG_486', 'ALERTA_NUEVAS_486', 'DEVOLUCION_486', 'DEVOLUCION_486_AEM')) / 5, '|',
                    CASE WHEN NOT EXISTS (SELECT 1 FROM mail.PLANTILLA WHERE CODIGO IN ('ASIG_EXPRESS_486', 'RETIROS_ACT_486', 'NOTIFICACION_RETIRO_486', 'CONFIRMACION_ACT_486',
                                                                                      'PAGOS_NO_ACTUALIZADOS_486', 'ERROR_PROCESO_486', 'DEVOLUCION_MASIVA_486', 'AVISO_DEVOLUCION_486')) THEN 1 ELSE 0 END) AS o) x;

/* Horas del arribo (bitac/bitact: solicitud, autorización y fin) */
DECLARE @act INT = (SELECT MIN(ID_CORRIDA) FROM ops.CORRIDA WHERE PROCESO = 'ACT');
EXEC ops.sp_marcar_arribo @act, 'solicitud', '2026-11-03T10:00:00';
EXEC ops.sp_marcar_arribo @act, 'AUTORIZACION', '2026-11-03T10:20:00';
EXEC ops.sp_marcar_arribo @act, 'AUTORIZACION', '2026-11-03T10:25:00';      -- la última marca es la que vale
EXEC ops.sp_marcar_arribo @act, 'FIN', '2026-11-03T11:00:00';
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT x.p, CASE WHEN x.e = x.o THEN 1 ELSE 0 END, CONCAT(N'esperado=[', x.e, N'] obtenido=[', x.o, N']')
FROM (SELECT N'ARRIBO: horas de solicitud, autorización y fin' AS p, N'25|35|1' AS e,
             (SELECT CONCAT(MIN_ESPERA_AUTORIZACION, '|', MIN_ARRIBO, '|', (SELECT COUNT(*) FROM ops.BITACORA WHERE ID_CORRIDA = @act AND PASO = 'ARRIBO AUTORIZACION'))
              FROM ops.v_TIEMPOS_CORRIDA WHERE ID_CORRIDA = @act) AS o) x;

/* Cuadre de pagos contra CYBER (BAJ.sql): CYBER trae todos menos uno, más uno ajeno */
DECLARE @pc INT = (SELECT MIN(ID_CORRIDA) FROM dat.PAGO_ARRIBADO WHERE ORIGEN = 'CORRIDA');
DECLARE @falta BIGINT = (SELECT MIN(ID) FROM dat.PAGO_ARRIBADO WHERE ID_CORRIDA = @pc AND ORIGEN = 'CORRIDA' AND CUENTA2 IS NOT NULL);
-- los arribados sin CUENTA2 (crédito que no está en el DAT) tampoco pueden aparecer en CYBER
DECLARE @sin_c2 INT = (SELECT COUNT(*) FROM dat.PAGO_ARRIBADO WHERE ID_CORRIDA = @pc AND ORIGEN = 'CORRIDA' AND CUENTA2 IS NULL);
INSERT INTO stg.CYBER_PAGO (CUENTA, MONTO, FECHA)
SELECT CUENTA2, CONVERT(VARCHAR(30), IMPORTE), '03/11/2026' FROM dat.PAGO_ARRIBADO WHERE ID_CORRIDA = @pc AND ORIGEN = 'CORRIDA' AND ID <> @falta
UNION ALL SELECT '486-999999', '10.00', '03/11/2026';
IF @pc IS NULL
    INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) VALUES (N'PAGOS: hay pagos arribados para el cuadre', 0, N'No hay pagos de ninguna actualización (¿falló la actualización?)');
ELSE
    EXEC ops.sp_cuadrar_pagos @pc;
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT x.p, CASE WHEN x.e = x.o THEN 1 ELSE 0 END, CONCAT(N'esperado=[', x.e, N'] obtenido=[', x.o, N']')
FROM (SELECT N'PAGOS: cuadre contra CYBER detecta el que no subió' AS p,
             CONCAT(1 + @sin_c2, '|AVISO|1|0') AS e,
             CONCAT((SELECT COUNT(*) FROM ops.RECHAZO WHERE ID_CORRIDA = @pc AND ORIGEN = 'CUADRE_PAGOS'), '|',
                    (SELECT TOP (1) ESTATUS FROM ops.BITACORA WHERE ID_CORRIDA = @pc AND PASO = 'CUADRE PAGOS' ORDER BY ID DESC), '|',
                    (SELECT COUNT(*) FROM ops.RECHAZO r JOIN dat.PAGO_ARRIBADO p ON p.ID = @falta
                     WHERE r.ID_CORRIDA = @pc AND r.ORIGEN = 'CUADRE_PAGOS' AND JSON_VALUE(r.DATOS, '$.CUENTA2') = p.CUENTA2
                       AND CAST(JSON_VALUE(r.DATOS, '$.IMPORTE') AS DECIMAL(15,2)) = p.IMPORTE), '|',
                    (SELECT COUNT(*) FROM stg.CYBER_PAGO)) AS o) x;

INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE)
SELECT N'Catálogo: perfil de correo asig.486.cdmx y sin COVID/Reestructura en las bases maestras', CASE WHEN x.o = N'0|0|1' THEN 1 ELSE 0 END, x.o
FROM (SELECT CONCAT((SELECT COUNT(*) FROM mail.PLANTILLA WHERE PERFIL_DBMAIL <> N'asig.486.cdmx'), '|',
                    (SELECT COUNT(*) FROM cfg.ARCHIVO_COLUMNA c JOIN cfg.ARCHIVO a ON a.ID_ARCHIVO = c.ID_ARCHIVO
                     WHERE a.CLIENTE = '486' AND c.CAMPO_DESTINO IN ('ETIQUETA', 'REE') AND a.CODIGO LIKE 'MAESTRA%'), '|',
                    (SELECT COUNT(*) FROM cfg.ARCHIVO_COLUMNA c JOIN cfg.ARCHIVO a ON a.ID_ARCHIVO = c.ID_ARCHIVO
                     WHERE a.CODIGO = 'MAESTRA_TDC' AND c.CAMPO_DESTINO = 'ENFOQUE')) AS o) x;

/* Avisos retirados (29/10): no deben quedar reglas ni plantillas */
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE)
SELECT N'REGLAS: sin avisos de saldos no actualizados, saldos iguales ni pagos sin subir', CASE WHEN x.o = N'0|0' THEN 1 ELSE 0 END, x.o
FROM (SELECT CONCAT((SELECT COUNT(*) FROM cfg.REGLA WHERE CODIGO IN ('SALDOS_NO_ACTUALIZADOS') OR CODIGO LIKE '%[_]SALDOS_IGUALES_DAT'), '|',
                    (SELECT COUNT(*) FROM mail.PLANTILLA WHERE CODIGO IN ('SALDOS_NO_ACTUALIZADOS_486', 'SALDOS_IGUALES_DAT_486', 'PAGOS_NO_SUBIERON_486'))) AS o) x;

/* Se revierten las corridas de etiquetado (de la más reciente a la más vieja) para seguir con el retroceso */
DECLARE @e0 INT = (SELECT MIN(ID_CORRIDA) FROM ops.CORRIDA WHERE PROCESO = 'ETI'), @ex INT;
BEGIN TRY
    WHILE 1 = 1
    BEGIN
        SET @ex = (SELECT MAX(ID_CORRIDA) FROM ops.CORRIDA WHERE PROCESO = 'ETI' AND ESTATUS = 'OK');
        IF @ex IS NULL BREAK;
        EXEC ops.sp_revertir_corrida @ex, 1;
    END;
END TRY
BEGIN CATCH
    INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT N'ETI: retroceso', 0, ERROR_MESSAGE();
END CATCH;
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT x.p, CASE WHEN x.e = x.o THEN 1 ELSE 0 END, CONCAT(N'esperado=[', x.e, N'] obtenido=[', x.o, N']')
FROM (SELECT N'ETI: retroceso deja el DAT como antes del etiquetado' AS p, N'900.00|REVERTIDA' AS e,
             CONCAT((SELECT SALDO1 FROM dat.DAT_486 WHERE RIESGO = '20000001'), '|', (SELECT ESTATUS FROM ops.CORRIDA WHERE ID_CORRIDA = @e0)) AS o) x;
GO

/* ---------------------------------------------------------------------
   RETROCESO: corridas 5, 4 y 3 (actualizaciones) y luego la 2 (asignación)
   (la 6, retiro por solicitud, ya se revirtió arriba)
   --------------------------------------------------------------------- */
BEGIN TRY
    EXEC ops.sp_revertir_corrida 3, 1;
    INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) VALUES (N'Retroceso fuera de orden debe rechazarse', 0, N'Se permitió');
END TRY
BEGIN CATCH
    INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT N'Retroceso fuera de orden se rechaza (50304)', CASE WHEN ERROR_NUMBER() = 50304 THEN 1 ELSE 0 END, ERROR_MESSAGE();
END CATCH;
GO
BEGIN TRY
    EXEC ops.sp_revertir_corrida 5, 1;
    EXEC ops.sp_revertir_corrida 4, 1;
    EXEC ops.sp_revertir_corrida 3, 1;
    INSERT INTO pru.RESULTADO (PRUEBA, OK) VALUES (N'Retroceso de las tres actualizaciones', 1);
END TRY
BEGIN CATCH
    INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) VALUES (N'Retroceso de las tres actualizaciones', 0, ERROR_MESSAGE());
END CATCH;
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT x.p, CASE WHEN x.e = x.o THEN 1 ELSE 0 END, CONCAT(N'esperado=[', x.e, N'] obtenido=[', x.o, N']')
FROM (SELECT N'Retroceso ACT: DAT como después de la asignación' AS p, N'8|0|1000.00|5000.00' AS e,
             CONCAT((SELECT COUNT(*) FROM dat.DAT_486), '|', (SELECT COUNT(*) FROM dat.PAGO_ARRIBADO), '|',
                    (SELECT SDO_ACT FROM dat.DAT_486 WHERE RIESGO = '1000000001'), '|',
                    (SELECT SDO_ACT FROM dat.DAT_486 WHERE RIESGO = '20000001')) AS o) x;
GO
BEGIN TRY
    EXEC ops.sp_revertir_corrida 2, 0;     -- vista previa: no cambia nada
    EXEC ops.sp_revertir_corrida 2, 1;
    INSERT INTO pru.RESULTADO (PRUEBA, OK) VALUES (N'Retroceso de la asignación', 1);
END TRY
BEGIN CATCH
    INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) VALUES (N'Retroceso de la asignación', 0, ERROR_MESSAGE());
END CATCH;
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT x.p, CASE WHEN x.e = x.o THEN 1 ELSE 0 END, CONCAT(N'esperado=[', x.e, N'] obtenido=[', x.o, N']')
FROM (SELECT N'Retroceso ASIG: DAT, consecutivo e histórico como al inicio' AS p, N'5|100000|A|B|1|REVERTIDA' AS e,
             CONCAT((SELECT COUNT(*) FROM dat.DAT_486), '|',
                    (SELECT ULTIMO_FOLIO FROM dat.FOLIO_CONSECUTIVO WHERE CLIENTE = '486'), '|',
                    (SELECT ESTATUS FROM dat.HISTORIA_FOLIO WHERE CUENTA = '1000000002'), '|',
                    (SELECT STRING_AGG(ESTATUS, ',') FROM dat.HISTORIA_FOLIO WHERE CUENTA = '20000009'), '|',
                    (SELECT COUNT(*) FROM dat.HISTORIA_FOLIO WHERE CUENTA = '20000009'), '|',
                    (SELECT ESTATUS FROM ops.CORRIDA WHERE ID_CORRIDA = 2)) AS o) x;
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT x.p, CASE WHEN x.e = x.o THEN 1 ELSE 0 END, CONCAT(N'esperado=[', x.e, N'] obtenido=[', x.o, N']')
FROM (SELECT N'Retroceso ASIG: la base maestra anterior de TDC vuelve a ser la vigente' AS p, N'1|0' AS e,
             CONCAT((SELECT CAST(VIGENTE AS INT) FROM dat.BASE_RECIBIDA_ARCHIVO WHERE ID_CORRIDA = 0 AND CODIGO = 'MAESTRA_TDC'), '|',
                    (SELECT COUNT(*) FROM dat.BASE_RECIBIDA_ARCHIVO WHERE ID_CORRIDA = 2)) AS o) x;
GO

/* ---------------------------------------------------------------------
   EXPORTAR archivos (vista previa: en Linux no hay automatización OLE ni xp_cmdshell)
   --------------------------------------------------------------------- */
DECLARE @p TABLE (ORDEN INT, TIPO VARCHAR(10), ARCHIVO VARCHAR(50), RUTA NVARCHAR(400), CHARSET VARCHAR(30), EOL VARCHAR(4), ENCABEZADO BIT, LINEAS INT, COMANDO NVARCHAR(4000));
INSERT INTO @p EXEC ops.sp_exportar_salidas @id_corrida = 2, @zip = 'RETIROS', @solo_mostrar = 1;
DECLARE @dir NVARCHAR(100) = N'C:\Confidencial\BANBAJ\486\SALIDAS\20261102_corrida2\';
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT x.p, CASE WHEN x.e = x.o THEN 1 ELSE 0 END, CONCAT(N'esperado=[', x.e, N'] obtenido=[', x.o, N']')
FROM (SELECT N'EXPORTAR: archivos de la asignación con nombre, carpeta y líneas' AS p,
             N'8|7|4|1|2|7|0|1|1|1|1|windows-1252:CRLF' AS e,
             CONCAT((SELECT LINEAS FROM @p WHERE RUTA = @dir + N'SCBSDOS.TXT'), '|',
                    (SELECT LINEAS FROM @p WHERE RUTA = @dir + N'SCBTEL.TXT'), '|',
                    (SELECT LINEAS FROM @p WHERE RUTA = @dir + N'SCBACTH_486NU.TXT'), '|',
                    (SELECT LINEAS FROM @p WHERE RUTA = @dir + N'SCBACTH_486REA.TXT'), '|',
                    (SELECT LINEAS FROM @p WHERE RUTA = @dir + N'SCBACTH_486.TXT'), '|',
                    (SELECT LINEAS FROM @p WHERE RUTA = @dir + N'sub_mst.TXT'), '|',
                    (SELECT COUNT(*) FROM @p WHERE RUTA LIKE @dir + N'MX[_]G1MCT[_]DVBJIG[_]20261102[_]%'), '|',
                    (SELECT COUNT(*) FROM @p WHERE RUTA = @dir + N'RETIROS_486_20261102.csv'), '|',
                    (SELECT COUNT(*) FROM @p WHERE RUTA = @dir + N'DAT486_20261102.txt'), '|',   -- DAT actualizado en TXT, en la carpeta de la corrida
                    (SELECT COUNT(*) FROM @p WHERE RUTA = @dir + N'cyber\RETIRO.sql'), '|',
                    (SELECT COUNT(*) FROM @p WHERE RUTA = @dir + N'cyber\TEL_ACTUALIZA.sql'), '|',
                    (SELECT STRING_AGG(CS, ',') FROM (SELECT DISTINCT CONCAT(CHARSET, ':', EOL) AS CS FROM @p WHERE TIPO <> 'ZIP') d)) AS o) x;
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT N'EXPORTAR: todo (archivos, scripts y ZIP) queda en la carpeta de la corrida; nada en Q: ni en Cyber_00',
       CASE WHEN COUNT(*) > 0 AND SUM(CASE WHEN RUTA LIKE REPLACE(@dir, N'_', N'[_]') + N'%' THEN 0 ELSE 1 END) = 0 THEN 1 ELSE 0 END,
       (SELECT STRING_AGG(CONCAT(TIPO, ':', RUTA), ' | ') FROM @p WHERE RUTA NOT LIKE REPLACE(@dir, N'_', N'[_]') + N'%')
FROM @p;
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT N'EXPORTAR: ZIP de retiros en la carpeta de la corrida con 7-Zip y la contraseña oculta',
       CASE WHEN RUTA LIKE @dir + N'RETIROS[_]PAG[_]486[_]%.zip' AND COMANDO LIKE N'""C:\Program Files\7-Zip\7z.exe" a -tzip -mem=ZipCrypto -p"********" -y "' + @dir + N'RETIROS[_]PAG[_]486[_]%.zip" "'
                 + @dir + N'RETIROS_486_20261102.csv""' THEN 1 ELSE 0 END, CONCAT(RUTA, ' | ', COMANDO)
FROM @p WHERE TIPO = 'ZIP';
DELETE FROM @p;
INSERT INTO @p EXEC ops.sp_exportar_salidas @id_corrida = 3, @solo_mostrar = 1;
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT x.p, CASE WHEN x.e = x.o THEN 1 ELSE 0 END, CONCAT(N'esperado=[', x.e, N'] obtenido=[', x.o, N']')
FROM (SELECT N'EXPORTAR: SCBPAG y scripts de saldos de la actualización' AS p, N'4|3' AS e,
             CONCAT((SELECT LINEAS FROM @p WHERE RUTA LIKE N'%\SCBPAG.TXT'), '|',
                    (SELECT COUNT(*) FROM @p WHERE TIPO = 'SCRIPT' AND ARCHIVO IN ('ACT_SALDOS', 'ACT_VENCIDO', 'ACT_PAGMIN'))) AS o) x;
GO

/* ---------------------------------------------------------------------
   CREDENCIALES y consultas a CYBER (sin Oracle: solo arma la consulta)
   --------------------------------------------------------------------- */
INSERT INTO cfg.CAPTURA_CREDENCIAL (SISTEMA, USUARIO, CLAVE) VALUES ('cyber_oracle', 'usuario_prueba', N'Clave$Prueba1');
INSERT INTO cfg.CAPTURA_CREDENCIAL (SISTEMA, USUARIO, CLAVE) VALUES ('CYBER_ORACLE', 'usuario_nuevo', N'Clave$Nueva2');   -- reemplaza
DECLARE @u NVARCHAR(128), @c NVARCHAR(256), @err NVARCHAR(4000) = N'';
EXEC cfg.sp_credencial_leer 'CYBER_ORACLE', @u OUTPUT, @c OUTPUT;
BEGIN TRY
    INSERT INTO cfg.CAPTURA_CREDENCIAL (SISTEMA, USUARIO, CLAVE) VALUES ('CYBER_ORACLE', 'x', N'********');
END TRY
BEGIN CATCH SET @err = CAST(ERROR_NUMBER() AS NVARCHAR(10)); END CATCH;
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT x.p, CASE WHEN x.e = x.o THEN 1 ELSE 0 END, CONCAT(N'esperado=[', x.e, N'] obtenido=[', x.o, N']')
FROM (SELECT N'CREDENCIAL: se guarda cifrada, se reemplaza y no se muestra' AS p, N'1|usuario_nuevo|1|********|0|50800' AS e,
             CONCAT((SELECT COUNT(*) FROM cfg.CREDENCIAL), '|', @u, '|', CASE WHEN @c = N'Clave$Nueva2' THEN 1 ELSE 0 END, '|',
                    (SELECT CLAVE FROM cfg.CAPTURA_CREDENCIAL WHERE SISTEMA = 'CYBER_ORACLE'), '|',
                    (SELECT COUNT(*) FROM cfg.CREDENCIAL WHERE CHARINDEX(CAST(N'Clave$Nueva2' AS VARBINARY(100)), CLAVE) > 0), '|', @err) AS o) x;

DECLARE @m TABLE (CONSULTA VARCHAR(20), SERVIDOR SYSNAME, ORACLE NVARCHAR(MAX), SQL_SERVER NVARCHAR(MAX));
INSERT INTO @m EXEC ops.sp_bajar_cyber 'pagos', @fecha = '2026-11-03', @solo_mostrar = 1;
INSERT INTO @m EXEC ops.sp_bajar_cyber 'STATUS', @solo_mostrar = 1;
SET @err = N'';
BEGIN TRY EXEC ops.sp_bajar_cyber 'TELEFONOS', @id_corrida = 2; END TRY
BEGIN CATCH SET @err = CAST(ERROR_NUMBER() AS NVARCHAR(10)); END CATCH;
INSERT INTO pru.RESULTADO (PRUEBA, OK, DETALLE) SELECT x.p, CASE WHEN x.e = x.o THEN 1 ELSE 0 END, CONCAT(N'esperado=[', x.e, N'] obtenido=[', x.o, N']')
FROM (SELECT N'CYBER: consultas por servidor vinculado (BAJ.sql, STATUS.SQL) y aviso si no está configurado' AS p, N'1|1|1|50823' AS e,
             CONCAT((SELECT COUNT(*) FROM @m WHERE CONSULTA = 'PAGOS' AND ORACLE LIKE N'%RCVRY.pmtfil%' AND ORACLE LIKE N'%DMCOMPANY = ''486''%'
                                                AND ORACLE LIKE N'%TO_DATE(''2026-11-03''%' AND SQL_SERVER LIKE N'INSERT INTO stg.CYBER_PAGO (CUENTA, MONTO, FECHA) EXEC (N''select PMACCT%) AT [[]CYBER];'), '|',
                    (SELECT COUNT(*) FROM @m WHERE CONSULTA = 'STATUS' AND ORACLE LIKE N'%DMSTATUS is null%'), '|',
                    (SELECT COUNT(*) FROM @m WHERE CONSULTA = 'PAGOS' AND SQL_SERVER LIKE N'%''''2026-11-03''''%'), '|', @err) AS o) x;
DELETE FROM cfg.CAPTURA_CREDENCIAL WHERE SISTEMA = 'CYBER_ORACLE';
GO

/* ---------------------------------------------------------------------
   TELÉFONOS DE CYBER (como G4_025_TELEFONOS): plan de numeración de la misma
   instancia y quejas por servidor vinculado (en la prueba, uno que apunta a sí mismo)
   --------------------------------------------------------------------- */
DROP TABLE IF EXISTS pru.CAT_PNM;
CREATE TABLE pru.CAT_PNM (LADA INT, SERIE INT, NUMINI INT, NUMFIN INT, TIPORED VARCHAR(10));
INSERT INTO pru.CAT_PNM VALUES (55, 1111, 0, 9999, 'MOVIL'), (55, 1111, 0, 9999, 'FIJO'), (477, 23, 0, 9999, 'fijo'), (81, 50, 0, 4999, 'MOVIL'), (99, 1, 0, 1, 'OTRO');
DROP TABLE IF EXISTS pru.telbaj;
CREATE TABLE pru.telbaj (grupo VARCHAR(2), cuenta VARCHAR(30), telo VARCHAR(20), telpho VARCHAR(20));
INSERT INTO pru.telbaj VALUES ('1', '486-200', '525511112222', ''), ('1', '486-201', '', '5533334444'), ('4', '025-1', '5599998888', ''),
                              ('1', 'X486', '5500000001', ''), ('1', '486-202', '123', '');
/* telbaj1 con otra intercalación (como en la 50.53): el union no debe fallar */
DROP TABLE IF EXISTS pru.telbaj1;
CREATE TABLE pru.telbaj1 (grupo VARCHAR(2) COLLATE Modern_Spanish_CI_AS, cuenta VARCHAR(30) COLLATE Modern_Spanish_CI_AS,
                          telo VARCHAR(20) COLLATE Modern_Spanish_CI_AS, telpho VARCHAR(20) COLLATE Modern_Spanish_CI_AS);
INSERT INTO pru.telbaj1 VALUES ('1', '486-203', '5577776666', '');
DECLARE @pnm_ant INT = (SELECT COUNT(*) FROM cfg.PLAN_NUMERACION), @base SYSNAME = DB_NAME(), @err NVARCHAR(4000) = N'';
DECLARE @id INT;
EXEC ops.sp_corrida_iniciar '486', 'ETI', '2026-11-04', NULL, @id OUTPUT;
/* G4_025_TELEFONOS (01/11): número basura y teléfono fuera del plan de numeración se descartan */
DECLARE @o NVARCHAR(4000);
UPDATE cfg.PARAMETRO SET VALOR = '1' WHERE CLIENTE = '486' AND CLAVE = 'TEL_EXIGIR_PNM';
UPDATE dat.DAT_486 SET TEL12 = '5555555555', TEL13 = '4778889999' WHERE CUENTA2 = (SELECT MIN(CUENTA2) FROM dat.DAT_486 WHERE CLIENTE = '486');
EXEC ops.sp_telefonos @id;
SET @o = CONCAT((SELECT COUNT(*) FROM ops.BITACORA WHERE ID_CORRIDA = @id AND PASO = 'TELEFONOS' AND MENSAJE LIKE N'%sin plan de numeración: 1 %'), '|',
                (SELECT COUNT(*) FROM ops.TELEFONO WHERE ID_CORRIDA = @id AND (TELEFONO LIKE '%8889999' OR TELEFONO LIKE '%55555555')));
EXEC pru.sp_igual N'TEL: fuera del plan de numeración y número basura (5555555555) no salen', N'1|0', @o;
SET @o = CONCAT((SELECT COUNT(*) FROM ops.BITACORA WHERE ID_CORRIDA = @id AND PASO = 'TELEFONOS' AND MENSAJE LIKE N'%sin plan de numeración: 0 %'), '|',
                (SELECT COUNT(*) FROM ops.TELEFONO WHERE ID_CORRIDA = @id AND TELEFONO LIKE '%8889999'));
UPDATE cfg.PARAMETRO SET VALOR = '0' WHERE CLIENTE = '486' AND CLAVE = 'TEL_EXIGIR_PNM';
EXEC ops.sp_telefonos @id;
SET @o = CONCAT((SELECT COUNT(*) FROM ops.BITACORA WHERE ID_CORRIDA = @id AND PASO = 'TELEFONOS' AND MENSAJE LIKE N'%sin plan de numeración: 0 %'), '|',
                (SELECT COUNT(*) FROM ops.TELEFONO WHERE ID_CORRIDA = @id AND TELEFONO = '8889999' AND AREA = '01477'));
EXEC pru.sp_igual N'TEL: con TEL_EXIGIR_PNM = 0 (de fábrica) sale como fijo (como telbnx.prg y Fox)', N'1|1', @o;
SET @o = (SELECT VALOR FROM cfg.PARAMETRO WHERE CLIENTE = '486' AND CLAVE = 'TEL_EXIGIR_PNM');
EXEC pru.sp_igual N'TEL: la semilla deja TEL_EXIGIR_PNM = 0 (lo que no está en el plan sube como fijo, como Fox)', N'0', @o;
UPDATE cfg.PARAMETRO SET VALOR = @base + N'.pru.CAT_PNM' WHERE CLIENTE = '486' AND CLAVE = 'PNM_TABLA';
UPDATE cfg.PARAMETRO SET VALOR = 'LOOP_PRUEBA' WHERE CLIENTE = '486' AND CLAVE = 'TELBAJ_LINKED_SERVER';
UPDATE cfg.PARAMETRO SET VALOR = @base + N'.pru.telbaj,' + @base + N'.pru.telbaj1' WHERE CLIENTE = '486' AND CLAVE = 'TELBAJ_TABLAS';
BEGIN TRY
    IF EXISTS (SELECT 1 FROM sys.servers WHERE name = 'LOOP_PRUEBA') EXEC sp_dropserver 'LOOP_PRUEBA', 'droplogins';
    EXEC sp_addlinkedserver @server = N'LOOP_PRUEBA', @srvproduct = N'', @provider = N'MSOLEDBSQL', @datasrc = N'localhost',
         @provstr = N'Encrypt=no;TrustServerCertificate=yes';
    EXEC sp_serveroption 'LOOP_PRUEBA', 'data access', 'true';
    EXEC sp_addlinkedsrvlogin @rmtsrvname = N'LOOP_PRUEBA', @useself = N'TRUE';
END TRY
BEGIN CATCH SET @err = ERROR_MESSAGE(); END CATCH;
/* SQL Server 2017 en Linux (CI) no tiene el proveedor MSOLEDBSQL: ahí se saltan las pruebas de servidores vinculados.
   El servidor del banco es 2017 en Windows y sí lo tiene (el diagnóstico prueba las conexiones a CYBER, 50.53 y 50.51). */
DECLARE @salta_vinculo BIT = 0;
BEGIN TRY EXEC (N'SELECT TOP (0) 1 FROM LOOP_PRUEBA.master.sys.objects'); END TRY
BEGIN CATCH
    IF CAST(SERVERPROPERTY('ProductMajorVersion') AS INT) = 14 AND EXISTS (SELECT 1 FROM sys.dm_os_host_info WHERE host_platform = N'Linux')
        SET @salta_vinculo = 1;
END CATCH;
EXEC ops.sp_telefonos_refrescar_cyber @id;
SET @o = (SELECT CONCAT(COUNT(*), '|', STRING_AGG(CONCAT(LADA, '-', SERIE, '-', TIPORED), '|') WITHIN GROUP (ORDER BY LADA, SERIE)) FROM cfg.PLAN_NUMERACION);
EXEC pru.sp_igual N'TEL CYBER: plan de numeración de CAT_PNM (serie con ceros, MOVIL gana, inválidos fuera)',
     N'3|477-023-FIJO|55-1111-MOVIL|81-0050-MOVIL', @o;
SET @o = (SELECT CONCAT(STRING_AGG(CONCAT(CUENTA, '|', TELEFONO), ',') WITHIN GROUP (ORDER BY CUENTA), NULLIF(CONCAT(' (', @err, ')'), ' ()')) FROM cfg.TEL_QUEJA_CYBER)
       + ISNULL((SELECT TOP (1) CONCAT(' [', LEFT(MENSAJE, 300), ']') FROM ops.BITACORA WHERE ID_CORRIDA = @id AND PASO = 'TELEFONOS CYBER' AND ESTATUS = 'AVISO'), '');
IF @salta_vinculo = 1 SET @o = N'<SALTADA>';
EXEC pru.sp_igual N'TEL CYBER: quejas del grupo 1 por el servidor vinculado (últimos 10 dígitos; tablas con distinta intercalación)',
     N'486-200|5511112222,486-201|5533334444,486-203|5577776666', @o;
/* A mano, sin corrida (instalación): también llena el plan; los mensajes salen en pantalla */
DELETE FROM cfg.PLAN_NUMERACION;
EXEC ops.sp_telefonos_refrescar_cyber;
SET @o = (SELECT COUNT(*) FROM cfg.PLAN_NUMERACION);
EXEC pru.sp_igual N'TEL CYBER: a mano (sin corrida) llena el plan de numeración', N'3', @o;
/* cfg.sp_telbaj_conectar crea los servidores vinculados de quejas y del plan de numeración */
UPDATE cfg.PARAMETRO SET VALOR = 'PRU_TELBAJ' WHERE CLIENTE = '486' AND CLAVE = 'TELBAJ_LINKED_SERVER';
UPDATE cfg.PARAMETRO SET VALOR = 'localhost' WHERE CLIENTE = '486' AND CLAVE = 'TELBAJ_ORIGEN';
UPDATE cfg.PARAMETRO SET VALOR = 'PRU_PNM' WHERE CLIENTE = '486' AND CLAVE = 'PNM_LINKED_SERVER';
UPDATE cfg.PARAMETRO SET VALOR = 'localhost' WHERE CLIENTE = '486' AND CLAVE = 'PNM_ORIGEN';
SET @err = NULL;
BEGIN TRY EXEC cfg.sp_telbaj_conectar; END TRY BEGIN CATCH SET @err = ERROR_MESSAGE(); END CATCH;
SET @o = CONCAT((SELECT STRING_AGG(CONCAT(name, '|', provider, '|', data_source, '|', CAST(is_rpc_out_enabled AS INT)), ',') WITHIN GROUP (ORDER BY name)
                 FROM sys.servers WHERE name IN ('PRU_TELBAJ', 'PRU_PNM')), NULLIF(CONCAT(' (', @err, ')'), ' ()'));
IF @salta_vinculo = 1 SET @o = N'<SALTADA>';
EXEC pru.sp_igual N'TEL CYBER: cfg.sp_telbaj_conectar crea los vínculos de quejas y de plan (proveedor, origen, rpc out)',
     N'PRU_PNM|MSOLEDBSQL|localhost|1,PRU_TELBAJ|MSOLEDBSQL|localhost|1', @o;
/* Cada servidor con su credencial: CYBER_SQL para el 50.53 y PNM_SQL para el 50.51; sin PNM_SQL el del plan usa CYBER_SQL */
DELETE FROM cfg.CREDENCIAL WHERE SISTEMA IN ('CYBER_SQL', 'PNM_SQL');
INSERT INTO cfg.CAPTURA_CREDENCIAL (SISTEMA, USUARIO, CLAVE) VALUES ('CYBER_SQL', N'usuario_53', N'Clave$53'), ('PNM_SQL', N'usuario_51', N'Clave$51');
SET @err = NULL;
BEGIN TRY EXEC cfg.sp_telbaj_conectar; END TRY BEGIN CATCH SET @err = ERROR_MESSAGE(); END CATCH;
SET @o = CONCAT((SELECT STRING_AGG(CONCAT(s.name, ':', l.remote_name), ',') WITHIN GROUP (ORDER BY s.name)
                 FROM sys.servers s JOIN sys.linked_logins l ON l.server_id = s.server_id WHERE s.name IN ('PRU_TELBAJ', 'PRU_PNM')), NULLIF(CONCAT(' (', @err, ')'), ' ()'));
DELETE FROM cfg.CREDENCIAL WHERE SISTEMA = 'PNM_SQL';
SET @err = NULL;
BEGIN TRY EXEC cfg.sp_telbaj_conectar; END TRY BEGIN CATCH SET @err = ERROR_MESSAGE(); END CATCH;
SET @o = CONCAT(@o, '|', (SELECT STRING_AGG(CONCAT(s.name, ':', l.remote_name), ',') WITHIN GROUP (ORDER BY s.name)
                          FROM sys.servers s JOIN sys.linked_logins l ON l.server_id = s.server_id WHERE s.name IN ('PRU_TELBAJ', 'PRU_PNM')), NULLIF(CONCAT(' (', @err, ')'), ' ()'));
DELETE FROM cfg.CREDENCIAL WHERE SISTEMA IN ('CYBER_SQL', 'PNM_SQL');
IF @salta_vinculo = 1 SET @o = N'<SALTADA>';
EXEC pru.sp_igual N'TEL CYBER: cada vínculo con su credencial (CYBER_SQL al 50.53, PNM_SQL al 50.51; sin PNM_SQL el plan usa CYBER_SQL)',
     N'PRU_PNM:usuario_51,PRU_TELBAJ:usuario_53|PRU_PNM:usuario_53,PRU_TELBAJ:usuario_53', @o;
IF EXISTS (SELECT 1 FROM sys.servers WHERE name = 'PRU_TELBAJ') EXEC sp_dropserver 'PRU_TELBAJ', 'droplogins';
IF EXISTS (SELECT 1 FROM sys.servers WHERE name = 'PRU_PNM') EXEC sp_dropserver 'PRU_PNM', 'droplogins';
UPDATE cfg.PARAMETRO SET VALOR = '' WHERE CLIENTE = '486' AND CLAVE IN ('TELBAJ_ORIGEN', 'PNM_ORIGEN', 'PNM_LINKED_SERVER');
/* Sin servidor vinculado ni tabla: avisa y conserva lo cargado */
UPDATE cfg.PARAMETRO SET VALOR = 'NO_EXISTE' WHERE CLIENTE = '486' AND CLAVE = 'TELBAJ_LINKED_SERVER';
UPDATE cfg.PARAMETRO SET VALOR = @base + N'.pru.NO_EXISTE' WHERE CLIENTE = '486' AND CLAVE = 'PNM_TABLA';
EXEC ops.sp_telefonos_refrescar_cyber @id;
SET @o = CONCAT((SELECT COUNT(*) FROM cfg.TEL_QUEJA_CYBER), '|', (SELECT COUNT(*) FROM cfg.PLAN_NUMERACION), '|',
                (SELECT COUNT(*) FROM ops.BITACORA WHERE ID_CORRIDA = @id AND PASO = 'TELEFONOS CYBER' AND ESTATUS = 'AVISO' AND MENSAJE LIKE N'%NO_EXISTE%'));
IF @salta_vinculo = 1 SET @o = N'<SALTADA>';
EXEC pru.sp_igual N'TEL CYBER: sin fuentes avisa y conserva quejas y plan', N'3|3|2', @o;
EXEC ops.sp_corrida_finalizar @id, 'OK', N'Prueba de teléfonos de CYBER';
IF EXISTS (SELECT 1 FROM sys.servers WHERE name = 'LOOP_PRUEBA') EXEC sp_dropserver 'LOOP_PRUEBA', 'droplogins';
GO

/* ---------------------------------------------------------------------
   Pasos automáticos (sql/78): scripts de la actualización en CYBER, cuadre de pagos,
   confirmación de la asignación, blanqueo de status y escritura de archivos
   --------------------------------------------------------------------- */
DECLARE @act INT = (SELECT MIN(s.ID_CORRIDA) FROM ops.CYBER_SCRIPT s JOIN ops.CORRIDA c ON c.ID_CORRIDA = s.ID_CORRIDA AND c.PROCESO = 'ACT' WHERE s.SCRIPT = 'ACT_SALDOS'),
        @r NVARCHAR(400), @rs NVARCHAR(2000) = N'';
DECLARE @ac TABLE (ORDEN INT, SCRIPT VARCHAR(40), LINEAS INT, ESTADO VARCHAR(20));
INSERT INTO @ac EXEC ops.sp_act_cyber @act, @solo_mostrar = 1;
SET @rs = (SELECT STRING_AGG(CONCAT(SCRIPT, ':', ESTADO), ',') WITHIN GROUP (ORDER BY ORDEN) FROM @ac);
EXEC pru.sp_igual N'ACT CYBER: los cuatro scripts de la actualización pendientes',
     N'ACT_SALDOS:PENDIENTE,ACT_VENCIDO:PENDIENTE,ACT_PAGMIN:PENDIENTE,ACT_PVS_REE:PENDIENTE', @rs;
EXEC ops.sp_act_cyber @act, @resultado = @r OUTPUT;           -- sin servidor vinculado: cada script queda en ERROR y se avisa una vez
SET @rs = CONCAT(@r, '|', (SELECT COUNT(*) FROM ops.BITACORA WHERE ID_CORRIDA = @act AND PASO LIKE 'ACT CYBER %' AND ESTATUS = 'ERROR'), '|',
                 (SELECT COUNT(*) FROM ops.BITACORA WHERE ID_CORRIDA = @act AND PASO = 'HALLAZGO' AND MENSAJE LIKE N'Actualización en CYBER con error:%'));
EXEC pru.sp_igual N'ACT CYBER: sin CYBER quedan los cuatro en ERROR y llega un hallazgo', N'ACTUALIZACION EN CYBER CON ERRORES|4|1', @rs;

/* Cuadre de pagos: espera mientras faltan pagos; a la hora límite avisa los que no subieron */
DECLARE @c INT;
EXEC ops.sp_corrida_iniciar '486', 'ACT', '2030-01-07', NULL, @c OUTPUT;
EXEC ops.sp_corrida_finalizar @c, 'OK', N'Prueba de cuadre';
INSERT INTO dat.PAGO_ARRIBADO (CLIENTE, CUENTA, CUENTA2, FE_PAG, IMPORTE, FE_REG, ID_CORRIDA)
VALUES ('486', 'C1', '486-901', '2030-01-06', 150.00, '2030-01-07', @c), ('486', 'C2', '486-902', '2030-01-06', 99.50, '2030-01-07', @c);
UPDATE cfg.PARAMETRO SET VALOR = '1' WHERE CLIENTE = '486' AND CLAVE = 'CUADRE_AUTOMATICO';
SET @rs = N'';
TRUNCATE TABLE stg.CYBER_PAGO;
EXEC ops.sp_cuadre_automatico @fecha = '2030-01-07', @sin_bajar = 1, @hora = '10:00', @resultado = @r OUTPUT; SET @rs += @r + N',';
INSERT INTO stg.CYBER_PAGO (CUENTA, MONTO, FECHA) VALUES (N'486-901', N'150.00', N'07/01/2030');
EXEC ops.sp_cuadre_automatico @fecha = '2030-01-07', @sin_bajar = 1, @hora = '12:00', @resultado = @r OUTPUT; SET @rs += @r + N',';
INSERT INTO stg.CYBER_PAGO (CUENTA, MONTO, FECHA) VALUES (N'486-901', N'150.00', N'07/01/2030');
EXEC ops.sp_cuadre_automatico @fecha = '2030-01-07', @sin_bajar = 1, @hora = '17:30', @resultado = @r OUTPUT; SET @rs += @r + N',';
EXEC ops.sp_cuadre_automatico @fecha = '2030-01-07', @sin_bajar = 1, @hora = '18:00', @resultado = @r OUTPUT; SET @rs += @r;
SET @rs = CONCAT(@rs, '|', (SELECT COUNT(*) FROM ops.RECHAZO WHERE ID_CORRIDA = @c AND ORIGEN = 'CUADRE_PAGOS'), '|',
                 (SELECT COUNT(*) FROM ops.BITACORA WHERE ID_CORRIDA = @c AND PASO = 'HALLAZGO' AND MENSAJE LIKE N'Pagos que no subieron a CYBER:%'));
EXEC pru.sp_igual N'CUADRE AUTO: espera al SCBPAG, a la hora límite avisa el pago que no subió y no repite',
     N'ESPERANDO PAGOS EN CYBER (0 de 2),ESPERANDO PAGOS EN CYBER (1 de 2),PAGOS SIN SUBIR: 1,CUADRE TERMINADO|1|1', @rs;
/* Plano de faltantes: SCBPAG_FALTANTES con solo el pago que no subió (486-902, 99.50), 104 posiciones como el SCBPAG */
SET @rs = CONCAT((SELECT COUNT(*) FROM ops.SALIDA_LINEA WHERE ID_CORRIDA = @c AND ARCHIVO = 'SCBPAG_FALTANTES'), '|',
                 (SELECT MIN(LEN(LINEA + 'x') - 1) FROM ops.SALIDA_LINEA WHERE ID_CORRIDA = @c AND ARCHIVO = 'SCBPAG_FALTANTES'), '|',
                 (SELECT COUNT(*) FROM ops.SALIDA_LINEA WHERE ID_CORRIDA = @c AND ARCHIVO = 'SCBPAG_FALTANTES' AND LINEA LIKE N'5001486-902 %'), '|',
                 (SELECT COUNT(*) FROM ops.PAGO_FALTANTE f JOIN dat.PAGO_ARRIBADO p ON p.ID = f.ID_PAGO WHERE f.ID_CORRIDA = @c AND p.CUENTA2 = '486-902'));
/* Ya subido el que faltaba: al volver a cuadrar, el plano queda vacío */
INSERT INTO stg.CYBER_PAGO (CUENTA, MONTO, FECHA) VALUES (N'486-901', N'150.00', N'07/01/2030'), (N'486-902', N'99.50', N'07/01/2030');
EXEC ops.sp_cuadrar_pagos @c, @silencioso = 1;
SET @rs = CONCAT(@rs, '|', (SELECT COUNT(*) FROM ops.SALIDA_LINEA WHERE ID_CORRIDA = @c AND ARCHIVO = 'SCBPAG_FALTANTES'), '|',
                 (SELECT COUNT(*) FROM ops.PAGO_FALTANTE WHERE ID_CORRIDA = @c));
EXEC pru.sp_igual N'PAGOS FALTANTES: plano SCBPAG_FALTANTES (formato SCBPAG) solo con lo que no subió; al cuadrar de nuevo se vacía',
     N'1|104|1|1|0|0', @rs;
UPDATE cfg.PARAMETRO SET VALOR = '0' WHERE CLIENTE = '486' AND CLAVE = 'CUADRE_AUTOMATICO';

/* Confirmación: solo con correos y teléfonos OK; marca el fin del arribo y manda CONFIRMACION_ASIG_486 una vez */
DECLARE @g INT;
EXEC ops.sp_corrida_iniciar '486', 'ASIG', '2030-01-07', NULL, @g OUTPUT;
EXEC ops.sp_corrida_finalizar @g, 'OK', N'Prueba de confirmación';
UPDATE cfg.PARAMETRO SET VALOR = '1' WHERE CLIENTE = '486' AND CLAVE = 'ARRIBO_AUTOMATICO';
DECLARE @dif0 NVARCHAR(400) = ops.fn_archivos_diferidos(@g);       -- recién terminada: SCBTEL y gescar esperan
UPDATE cfg.PARAMETRO SET VALOR = '1' WHERE CLIENTE = '486' AND CLAVE = 'CONFIRMACION_AUTOMATICA';
EXEC ops.sp_log @g, 'ARRIBO CORREOS', 'OK', 1, N'prueba';
EXEC ops.sp_arribo_posterior @g;                               -- falta teléfonos: no confirma
SET @rs = CAST((SELECT COUNT(*) FROM mail.ENVIO WHERE ID_CORRIDA = @g AND PLANTILLA = 'CONFIRMACION_ASIG_486') AS NVARCHAR(10));
EXEC ops.sp_log @g, 'ARRIBO TELEFONOS', 'OK', 1, N'prueba';
EXEC ops.sp_arribo_posterior @g;                               -- falta el gescar sin teléfono (el SCBTEL no ha subido): no confirma
SET @rs = CONCAT(@rs, '|', (SELECT COUNT(*) FROM mail.ENVIO WHERE ID_CORRIDA = @g AND PLANTILLA = 'CONFIRMACION_ASIG_486'));
/* Archivos diferidos de esta corrida en cada momento del arribo */
DECLARE @dif NVARCHAR(1000) = CONCAT(ops.fn_archivos_diferidos(@g), '|');
EXEC ops.sp_log @g, 'GESCAR SIN TELEFONO', 'OK', 0, N'prueba';
EXEC ops.sp_arribo_posterior @g;                               -- falta que suba el SCBTEL: no confirma
SET @rs = CONCAT(@rs, '|', (SELECT COUNT(*) FROM mail.ENVIO WHERE ID_CORRIDA = @g AND PLANTILLA = 'CONFIRMACION_ASIG_486'));
EXEC ops.sp_log @g, 'ARRIBO SCBTEL', 'OK', 0, N'prueba';
EXEC ops.sp_arribo_posterior @g;
EXEC ops.sp_arribo_posterior @g;                               -- no repite
SET @rs = CONCAT(@rs, '|', (SELECT COUNT(*) FROM mail.ENVIO WHERE ID_CORRIDA = @g AND PLANTILLA = 'CONFIRMACION_ASIG_486'), '|',
                 (SELECT COUNT(*) FROM ops.BITACORA WHERE ID_CORRIDA = @g AND PASO = 'ARRIBO FIN'), '|',
                 (SELECT COUNT(*) FROM ops.BITACORA WHERE ID_CORRIDA = @g AND PASO = 'CONFIRMACION AUTOMATICA' AND ESTATUS = 'OK'));
EXEC pru.sp_igual N'CONFIRMACION AUTO: espera teléfonos, correos, el gescar sin teléfono y el SCBTEL arriba, marca el fin y manda el correo una sola vez', N'0|0|0|1|1|1', @rs;
EXEC ops.sp_log @g, 'ARRIBO SALDOS', 'OK', 0, N'prueba';
SET @dif = CONCAT(@dif0, '|', @dif, ISNULL(ops.fn_archivos_diferidos(@g), N'(nada)'));
UPDATE cfg.PARAMETRO SET VALOR = '0' WHERE CLIENTE = '486' AND CLAVE = 'ARRIBO_AUTOMATICO';
DELETE FROM ops.BITACORA WHERE ID_CORRIDA = @g AND PASO = 'ARRIBO SALDOS';
SET @dif = CONCAT(@dif, '|', ISNULL(ops.fn_archivos_diferidos(@g), N'(nada)'));
UPDATE cfg.PARAMETRO SET VALOR = '1' WHERE CLIENTE = '486' AND CLAVE = 'ARRIBO_AUTOMATICO';
EXEC pru.sp_igual N'ARRIBO: archivos diferidos (al terminar SCBTEL y gescar, también sin teléfono; con teléfonos OK solo gescar; con saldos nada; sin arribo automático nada)',
     N'GESCAR_NVA,GESCAR_REA,GESCAR_SINTEL,GESCAR_TEL_ERRONEO,SCBTEL|GESCAR_NVA,GESCAR_REA,GESCAR_SINTEL,GESCAR_TEL_ERRONEO|(nada)|(nada)', @dif;
UPDATE cfg.PARAMETRO SET VALOR = '0' WHERE CLIENTE = '486' AND CLAVE = 'CONFIRMACION_AUTOMATICA';

/* Blanqueo: fuera de los días 1 a 10 no hace nada; dentro, sin CYBER queda en ERROR con hallazgo */
DECLARE @g15 INT;
EXEC ops.sp_corrida_iniciar '486', 'ASIG', '2030-01-15', NULL, @g15 OUTPUT;
EXEC ops.sp_corrida_finalizar @g15, 'OK', N'Prueba de blanqueo';
UPDATE cfg.PARAMETRO SET VALOR = '1' WHERE CLIENTE = '486' AND CLAVE = 'BLANQUEO_AUTOMATICO';
EXEC ops.sp_blanqueo_automatico @g15;
EXEC ops.sp_blanqueo_automatico @g;
EXEC ops.sp_blanqueo_automatico @g;                            -- una vez por corrida
SET @rs = CONCAT((SELECT MAX(ESTATUS) FROM ops.BITACORA WHERE ID_CORRIDA = @g15 AND PASO = 'BLANQUEO AUTOMATICO' AND MENSAJE LIKE N'Hoy no toca%'), '|',
                 (SELECT COUNT(*) FROM ops.BITACORA WHERE ID_CORRIDA = @g AND PASO = 'BLANQUEO AUTOMATICO' AND ESTATUS = 'ERROR'), '|',
                 (SELECT COUNT(*) FROM ops.BITACORA WHERE ID_CORRIDA = @g AND PASO = 'HALLAZGO' AND MENSAJE LIKE N'Blanqueo de status con error:%'));
EXEC pru.sp_igual N'BLANQUEO AUTO: respeta los días, sin CYBER queda en ERROR con hallazgo y no repite', N'OK|1|1', @rs;
UPDATE cfg.PARAMETRO SET VALOR = '0' WHERE CLIENTE = '486' AND CLAVE = 'BLANQUEO_AUTOMATICO';

/* Escritura automática: apagada no hace nada; encendida deja constancia (OK o ERROR con hallazgo) */
EXEC ops.sp_exportar_auto @g15;
UPDATE cfg.PARAMETRO SET VALOR = '1' WHERE CLIENTE = '486' AND CLAVE = 'EXPORTAR_AUTOMATICO';
EXEC ops.sp_exportar_auto @g15;
UPDATE cfg.PARAMETRO SET VALOR = '0' WHERE CLIENTE = '486' AND CLAVE = 'EXPORTAR_AUTOMATICO';
SET @rs = CAST((SELECT COUNT(*) FROM ops.BITACORA WHERE ID_CORRIDA = @g15 AND PASO = 'EXPORTAR AUTOMATICO') AS NVARCHAR(10));
EXEC pru.sp_igual N'EXPORTAR AUTO: apagado no escribe; encendido deja constancia en la bitácora', N'1', @rs;
GO

/* ---------------------------------------------------------------------
   VALIDACIÓN DE LA ENTRADA (17/11): funciones, layout, datos y catálogos
   --------------------------------------------------------------------- */
DECLARE @rs NVARCHAR(4000);
SET @rs = CONCAT(cfg.fn_patron_encabezado(N'Saldo PRIME total asignado al 11/11/2026'), '|', cfg.fn_patron_encabezado(N'TEL_CERT'), '|',
                 cfg.fn_patron_encabezado(N'ESTATUS 01 ENE'), '|', cfg.fn_patron_encabezado(N'ADEUDO TOTAL  QUERY  01 ENE'));
EXEC pru.sp_igual N'LAYOUT: patrón desde el encabezado (fecha, guion bajo y mes, como el generador)',
     N'Saldo PRIME total asignado al %|TEL[_]CERT|ESTATUS [0-9][0-9] %|ADEUDO TOTAL  QUERY  [0-9][0-9] %', @rs;
SET @rs = CONCAT(cfg.fn_catalogo('486', 'TRAMO_TDC', '45'), '|', cfg.fn_catalogo('486', 'TRAMO_TDC', '30-59'), '|',
                 cfg.fn_catalogo('486', 'ESTATUS_CONSUMO', 'vigente'), '|', cfg.fn_catalogo('486', 'TIPO_CREDITO_CONSUMO', N'Nómina Revolvente'), '|',
                 cfg.fn_catalogo('486', 'TIPO_CREDITO_CONSUMO', N'PERSONAL REESTRUCTURADO'), '|', cfg.fn_catalogo('486', 'ENFOQUE_TDC_90', N'LIQUIDACIÓN'), '|',
                 cfg.fn_catalogo('486', 'ENFOQUE_TDC_90', N'LIQUIDACION TOTAL'), '|', ISNULL(cfg.fn_catalogo('486', 'CARTERA_CONSUMO', 'OTRA'), '(nulo)'));
EXEC pru.sp_igual N'CATALOGO: exacto, patrón y orden, sin acentos; fuera de catálogo = nulo', N'VEN|VEN|VIG|NOMINA REV|PERSONAL|CAS|VEN|(nulo)', @rs;
SET @rs = cfg.fn_enmascarar(N'Ab-12@x.com');
EXEC pru.sp_igual N'VALIDACION: valor enmascarado (letra x, dígito 9)', N'xx-99@x.xxx', @rs;
GO

/* Layout: el banco le cambió el nombre a la columna de SALDO2 en TDC */
UPDATE cfg.ARCHIVO SET RUTA = '/datos/asig_layout/' WHERE CLIENTE = '486' AND PROCESO = 'ASIG';
UPDATE cfg.PARAMETRO SET VALOR = '0' WHERE CLIENTE = '486' AND CLAVE = 'ASIG_REQUIERE_ACT';
DECLARE @id INT, @err INT, @rs NVARCHAR(4000), @c INT, @dat0 INT = (SELECT COUNT(*) FROM dat.DAT_486);
BEGIN TRY
    EXEC ops.sp_asignacion_486 @fecha = '2026-11-02', @hora_llegada = '09:00', @id_corrida = @id OUTPUT;
END TRY
BEGIN CATCH
    SET @err = ERROR_NUMBER();
END CATCH;
SET @c = (SELECT MAX(ID_CORRIDA) FROM ops.CORRIDA WHERE PROCESO = 'ASIG');
SET @rs = CONCAT(@err, '|', (SELECT ESTATUS FROM ops.CORRIDA WHERE ID_CORRIDA = @c), '|',
                 (SELECT STRING_AGG(CONCAT(CODIGO, '.', CAMPO), ',') FROM ops.VALIDACION_ENTRADA WHERE ID_CORRIDA = @c AND TIPO = 'LAYOUT' AND DETIENE = 1), '|',
                 (SELECT ESTATUS FROM ops.ARCHIVO_CARGADO WHERE ID_CORRIDA = @c AND CODIGO = 'MAESTRA_TDC'), '|',
                 (SELECT COUNT(*) FROM mail.ENVIO WHERE ID_CORRIDA = @c AND PLANTILLA = 'VALIDACION_ENTRADA_486'), '|',
                 (SELECT COUNT(*) FROM ops.BITACORA WHERE ID_CORRIDA = @c AND PASO = 'VALIDACION ENTRADA' AND ESTATUS = 'ERROR'), '|',
                 CASE WHEN (SELECT COUNT(*) FROM dat.DAT_486) = @dat0 THEN 'DAT igual' ELSE 'DAT cambió' END, '|',
                 (SELECT COUNT(*) FROM dat.BASE_RECIBIDA_ARCHIVO WHERE ID_CORRIDA = @c));
EXEC pru.sp_igual N'LAYOUT: columna renombrada detiene la asignación (50025, CANCELADA), avisa y no toca el DAT ni la base maestra',
     N'50025|CANCELADA|MAESTRA_TDC.SALDO2|LAYOUT|1|1|DAT igual|0', @rs;
DECLARE @r TABLE (PARA NVARCHAR(MAX), CC NVARCHAR(MAX), CCO NVARCHAR(MAX), ASUNTO NVARCHAR(255), CUERPO_HTML NVARCHAR(MAX), ADJUNTOS NVARCHAR(MAX));
DECLARE @m NVARCHAR(2048);
INSERT INTO @r EXEC ops.sp_validacion_entrada_avisar @c, @m OUTPUT, @solo_prueba = 1;
SELECT @rs = CONCAT(CASE WHEN ASUNTO LIKE N'%Asignación detenida por la validación%' THEN 1 ELSE 0 END,
                    CASE WHEN CUERPO_HTML LIKE N'%MONTO LIQUIDACION A PLAZOS%' THEN 1 ELSE 0 END,
                    CASE WHEN CUERPO_HTML LIKE N'%cfg.sp[_]layout[_]cambiar%' THEN 1 ELSE 0 END,
                    CASE WHEN CUERPO_HTML LIKE N'%ops.sp[_]asignacion[_]486 @fecha = ''2026-11-02''%' THEN 1 ELSE 0 END,
                    CASE WHEN CUERPO_HTML NOT LIKE N'%{{%' THEN 1 ELSE 0 END,
                    CASE WHEN PARA = N'asig.486.cdmx@sertec.com.mx' THEN 1 ELSE 0 END,
                    CASE WHEN @m LIKE N'%MAESTRA[_]TDC: falta SALDO2%' THEN 1 ELSE 0 END) FROM @r;
EXEC pru.sp_igual N'LAYOUT: el correo al equipo trae el encabezado nuevo, cómo cambiar la matriz y cómo volver a correr', N'1111111', @rs;

/* El equipo corrige la matriz con una sola instrucción */
DECLARE @lc TABLE (ARCHIVO VARCHAR(50), CAMPO SYSNAME, PATRON_ANTES NVARCHAR(200), PATRON_NUEVO NVARCHAR(200), ACTIVO BIT,
                   ULTIMO_ARCHIVO DATETIME2(0), EN_EL_ULTIMO_ARCHIVO NVARCHAR(MAX));
INSERT INTO @lc EXEC cfg.sp_layout_cambiar 'MAESTRA_TDC', 'SALDO2', N'MONTO LIQUIDACION A PLAZOS';
SET @rs = CONCAT((SELECT EN_EL_ULTIMO_ARCHIVO FROM @lc), '|',
                 (SELECT CASE WHEN c.EDITADO_POR IS NOT NULL THEN 1 ELSE 0 END FROM cfg.ARCHIVO_COLUMNA c JOIN cfg.ARCHIVO a ON a.ID_ARCHIVO = c.ID_ARCHIVO
                  WHERE a.CODIGO = 'MAESTRA_TDC' AND c.CAMPO_DESTINO = 'SALDO2'), '|',
                 (SELECT COUNT(*) FROM cfg.LAYOUT_HISTORIAL WHERE CODIGO = 'MAESTRA_TDC' AND CAMPO = 'SALDO2' AND DATO = 'PATRON_ENCABEZADO'
                  AND ANTES = N'MONTO A CUBRIR PLAZOS PAGO LIQUIDACION' AND DESPUES = N'MONTO LIQUIDACION A PLAZOS'), '|',
                 (SELECT ESTADO FROM cfg.v_LAYOUT WHERE ARCHIVO = 'MAESTRA_TDC' AND CAMPO = 'SALDO2'));
EXEC pru.sp_igual N'LAYOUT: cfg.sp_layout_cambiar prueba el encabezado contra el último archivo, marca el campo y deja historial',
     N'columna 31: MONTO LIQUIDACION A PLAZOS|1|1|OK', @rs;
DECLARE @c2 INT, @n INT;
EXEC ops.sp_corrida_iniciar '486', 'ASIG', '2030-02-01', NULL, @c2 OUTPUT;
SET @err = 0;
BEGIN TRY
    EXEC ops.sp_cargar_proceso @c2, @n OUTPUT;
END TRY
BEGIN CATCH
    SET @err = ERROR_NUMBER();
END CATCH;
EXEC ops.sp_corrida_finalizar @c2, 'CANCELADA', N'Prueba: carga con la matriz corregida';
DELETE FROM dat.BASE_RECIBIDA WHERE ID_CORRIDA = @c2;
DELETE FROM dat.BASE_RECIBIDA_ARCHIVO WHERE ID_CORRIDA = @c2;
SET @rs = CONCAT(@err, '|', (SELECT COUNT(*) FROM ops.VALIDACION_ENTRADA WHERE ID_CORRIDA = @c2 AND DETIENE = 1), '|',
                 (SELECT STRING_AGG(ESTATUS, ',') WITHIN GROUP (ORDER BY CODIGO) FROM ops.ARCHIVO_CARGADO WHERE ID_CORRIDA = @c2 AND ESTATUS <> 'NO_RECIBIDO'));
EXEC pru.sp_igual N'LAYOUT: con la matriz corregida la carga pasa la validación', N'0|0|CARGADO,CARGADO', @rs;
/* Se regresa al valor de fábrica (el patrón y la marca) */
UPDATE c SET PATRON_ENCABEZADO = N'MONTO A CUBRIR PLAZOS PAGO LIQUIDACION'
FROM cfg.ARCHIVO_COLUMNA c JOIN cfg.ARCHIVO a ON a.ID_ARCHIVO = c.ID_ARCHIVO WHERE a.CODIGO = 'MAESTRA_TDC' AND c.CAMPO_DESTINO = 'SALDO2';
UPDATE c SET EDITADO_POR = NULL, FE_EDICION = NULL
FROM cfg.ARCHIVO_COLUMNA c JOIN cfg.ARCHIVO a ON a.ID_ARCHIVO = c.ID_ARCHIVO WHERE a.CODIGO = 'MAESTRA_TDC' AND c.CAMPO_DESTINO = 'SALDO2';
BEGIN TRY
    EXEC cfg.sp_layout_cambiar 'MAESTRA_TDC', 'NO_EXISTE', N'X';
    SET @err = 0;
END TRY
BEGIN CATCH
    SET @err = ERROR_NUMBER();
END CATCH;
SET @rs = CAST(@err AS NVARCHAR(10));
EXEC pru.sp_igual N'LAYOUT: campo que no existe se rechaza (50042)', N'50042', @rs;
GO

/* Datos: teléfono con letras, una cuenta en la columna de saldo, estatus nuevo, correo sin forma de correo */
UPDATE cfg.ARCHIVO SET RUTA = '/datos/asig_datos/' WHERE CLIENTE = '486' AND PROCESO = 'ASIG';
DECLARE @id INT, @err INT, @rs NVARCHAR(4000), @c INT, @dat0 INT = (SELECT COUNT(*) FROM dat.DAT_486);
BEGIN TRY
    EXEC ops.sp_asignacion_486 @fecha = '2026-11-02', @hora_llegada = '09:00', @id_corrida = @id OUTPUT;
END TRY
BEGIN CATCH
    SET @err = ERROR_NUMBER();
END CATCH;
SET @c = (SELECT MAX(ID_CORRIDA) FROM ops.CORRIDA WHERE PROCESO = 'ASIG');
SET @rs = CONCAT(@err, '|', (SELECT ESTATUS FROM ops.CORRIDA WHERE ID_CORRIDA = @c), '|',
                 (SELECT STRING_AGG(CONCAT(CODIGO, '.', CAMPO, '.', TIPO), ',') WITHIN GROUP (ORDER BY CODIGO, CAMPO, TIPO)
                  FROM ops.VALIDACION_ENTRADA WHERE ID_CORRIDA = @c AND DETIENE = 1), '|',
                 CASE WHEN (SELECT COUNT(*) FROM dat.DAT_486) = @dat0 THEN 'DAT igual' ELSE 'DAT cambió' END);
EXEC pru.sp_igual N'DATOS: anomalías detienen la asignación sin tocar el DAT',
     N'50025|CANCELADA|MAESTRA_CONSUMO.CORREO2.CORREO,MAESTRA_CONSUMO.SEGMENTO.CATALOGO,MAESTRA_TDC.SDO_VDO.MAXIMO,MAESTRA_TDC.TEL1.TELEFONO|DAT igual', @rs;
SET @rs = CONCAT((SELECT EJEMPLOS FROM ops.VALIDACION_ENTRADA WHERE ID_CORRIDA = @c AND CAMPO = 'SEGMENTO' AND TIPO = 'CATALOGO'), '|',
                 (SELECT CONCAT(ANOMALOS, '/', REVISADOS, ':', EJEMPLOS) FROM ops.VALIDACION_ENTRADA WHERE ID_CORRIDA = @c AND CAMPO = 'TEL1' AND TIPO = 'TELEFONO'), '|',
                 (SELECT ESTATUS FROM ops.BITACORA WHERE ID_CORRIDA = @c AND PASO = 'VALIDACION DATOS MAESTRA_TDC'));
EXEC pru.sp_igual N'DATOS: ejemplos (catálogo tal cual; lo demás enmascarado con su renglón) y bitácora por archivo',
     N'"EN REVISION" (1)|1/3:renglón 3: xxx xxxxxxxx|ERROR', @rs;
/* Layout real de TDC (11/11): VEN2 trae vacío el saldo actualizado; ya no se rechaza (toma el saldo PRIME en la homologación) */
SET @rs = CONCAT((SELECT COUNT(*) FROM stg.ENT_MAESTRA_TDC WHERE ID_CORRIDA = @c AND RIESGO = '1000000009' AND SDO_ACT IS NULL), '|',
                 (SELECT COUNT(*) FROM ops.RECHAZO WHERE ID_CORRIDA = @c AND ORIGEN = 'MAESTRA_TDC'));
EXEC pru.sp_igual N'DATOS: saldo actualizado de TDC vacío no rechaza el renglón (PERMITE_VACIO)', N'1|0', @rs;

/* El equipo agrega el estatus nuevo al catálogo y vuelve a correr: ya solo quedan las otras anomalías */
DECLARE @k TABLE (CATALOGO VARCHAR(40), VALOR_ORIGEN NVARCHAR(200), VALOR_DESTINO NVARCHAR(200), ORDEN INT, ACTIVO BIT, ALTA_POR VARCHAR(10), USUARIO SYSNAME, FE_MOD DATETIME2(0));
INSERT INTO @k EXEC cfg.sp_catalogo_alta 'ESTATUS_CONSUMO', N'EN REVISION', N'VEN';
SET @rs = CONCAT((SELECT CONCAT(VALOR_DESTINO, ':', ALTA_POR) FROM @k WHERE VALOR_ORIGEN = N'EN REVISION'), '|',
                 cfg.fn_catalogo('486', 'ESTATUS_CONSUMO', N'en revisión'), '|',
                 (SELECT MAX(VALIDA) FROM cfg.v_CATALOGO WHERE CATALOGO = 'ESTATUS_CONSUMO'));
EXEC pru.sp_igual N'CATALOGO: el equipo agrega un valor con cfg.sp_catalogo_alta (sin acentos ni mayúsculas)', N'VEN:EQUIPO|VEN|1', @rs;
BEGIN TRY
    EXEC ops.sp_asignacion_486 @fecha = '2026-11-02', @hora_llegada = '09:00', @id_corrida = @id OUTPUT;
END TRY
BEGIN CATCH
    SET @err = ERROR_NUMBER();
END CATCH;
SET @c = (SELECT MAX(ID_CORRIDA) FROM ops.CORRIDA WHERE PROCESO = 'ASIG');
SET @rs = CONCAT(@err, '|', (SELECT STRING_AGG(CONCAT(CODIGO, '.', CAMPO, '.', TIPO), ',') WITHIN GROUP (ORDER BY CODIGO, CAMPO, TIPO)
                             FROM ops.VALIDACION_ENTRADA WHERE ID_CORRIDA = @c AND DETIENE = 1));
EXEC pru.sp_igual N'CATALOGO: con el valor agregado, la segunda corrida ya no lo marca',
     N'50025|MAESTRA_CONSUMO.CORREO2.CORREO,MAESTRA_TDC.SDO_VDO.MAXIMO,MAESTRA_TDC.TEL1.TELEFONO', @rs;
EXEC cfg.sp_catalogo_alta 'ESTATUS_CONSUMO', N'EN REVISION', N'VEN', @activo = 0;
BEGIN TRY
    EXEC cfg.sp_catalogo_alta 'NO_EXISTE', N'X', N'Y';
    SET @err = 0;
END TRY
BEGIN CATCH
    SET @err = ERROR_NUMBER();
END CATCH;
SET @rs = CONCAT(@err, '|', ISNULL(cfg.fn_catalogo('486', 'ESTATUS_CONSUMO', N'EN REVISION'), '(nulo)'));
EXEC pru.sp_igual N'CATALOGO: catálogo inexistente se rechaza (50044) y un valor dado de baja ya no aplica', N'50044|(nulo)', @rs;

/* Homologación por catálogo con el layout real de TDC: tramo como rango, saldo vacío, enfoque con acento, reestructura */
DECLARE @h INT;
EXEC ops.sp_corrida_iniciar '486', 'ASIG', '2030-02-02', NULL, @h OUTPUT;
INSERT INTO stg.ENT_MAESTRA_TDC (ID_CORRIDA, FILA, PRIME4DIG, RIESGO, RFC, SDO_ACT, SDO_VDO, SALDO2, TRAMO, SEGMENTO, ENFOQUE, GARAN, ETIQUETA1)
VALUES (@h, 2, '10000000099991', '1000000091', 'XAXX010101000', NULL, 650, 300, '30-59', 'VEN2', '-', '1', 'COSECHA 2'),
       (@h, 3, '10000000099992', '1000000092', 'XAXX010101000', 800, 800, 300, '90+', 'VEN4', N'LIQUIDACIÓN', '0', '-'),
       (@h, 4, '10000000099993', '1000000093', 'XAXX010101000', 500, 500, 300, '0', 'BCOB', '-', '0', NULL);
EXEC ops.sp_homologar @h, 'stg.ENT_MAESTRA_TDC';
SELECT @rs = STRING_AGG(CONCAT(SDO_ACT, ':', ESTATUS2, ':', TIPO, ':', GARAN, ':', ETIQUETA1), '|') WITHIN GROUP (ORDER BY FILA)
FROM stg.ENT_MAESTRA_TDC WHERE ID_CORRIDA = @h;
EXEC ops.sp_corrida_finalizar @h, 'CANCELADA', N'Prueba de homologación por catálogo';
EXEC pru.sp_igual N'CATALOGO: homologación TDC (30-59 VEN y saldo vacío toma PRIME; 90+ LIQUIDACIÓN CAS; BCOB tramo 0 REE; garantizada; mora)',
     N'650.00:VEN:TDC_VEN:GARANTIZADA:MORA 2|800.00:CAS:TDC_CAS::|500.00:REE:TDC_REE::', @rs;
UPDATE cfg.ARCHIVO SET RUTA = '/datos/asig/' WHERE CLIENTE = '486' AND PROCESO = 'ASIG';
GO

/* ---------------------------------------------------------------------
   VALIDACIÓN DE LA ENTRADA en la actualización: el banco le cambió el nombre a SALDO
   --------------------------------------------------------------------- */
DECLARE @ruta_act NVARCHAR(400) = (SELECT TOP (1) RUTA FROM cfg.ARCHIVO WHERE CLIENTE = '486' AND PROCESO = 'ACT' ORDER BY ID_ARCHIVO);
UPDATE cfg.ARCHIVO SET RUTA = '/datos/act_layout/' WHERE CLIENTE = '486' AND PROCESO = 'ACT';
DECLARE @id INT, @err INT, @rs NVARCHAR(4000), @c INT;
BEGIN TRY
    EXEC ops.sp_actualizacion_486 @fecha = '2030-02-04', @id_corrida = @id OUTPUT;
END TRY
BEGIN CATCH
    SET @err = ERROR_NUMBER();
END CATCH;
SET @c = (SELECT MAX(ID_CORRIDA) FROM ops.CORRIDA WHERE PROCESO = 'ACT');
SET @rs = CONCAT(@err, '|', (SELECT ESTATUS FROM ops.CORRIDA WHERE ID_CORRIDA = @c), '|',
                 (SELECT STRING_AGG(CONCAT(CODIGO, '.', CAMPO), ',') FROM ops.VALIDACION_ENTRADA WHERE ID_CORRIDA = @c AND TIPO = 'LAYOUT' AND DETIENE = 1), '|',
                 (SELECT COUNT(*) FROM mail.ENVIO WHERE ID_CORRIDA = @c AND PLANTILLA = 'VALIDACION_ENTRADA_486'));
EXEC pru.sp_igual N'LAYOUT ACT: columna renombrada detiene la actualización y avisa', N'50025|CANCELADA|SALDOS_TDC.SDO_ACT|1', @rs;
DECLARE @r TABLE (PARA NVARCHAR(MAX), CC NVARCHAR(MAX), CCO NVARCHAR(MAX), ASUNTO NVARCHAR(255), CUERPO_HTML NVARCHAR(MAX), ADJUNTOS NVARCHAR(MAX));
DECLARE @m NVARCHAR(2048);
INSERT INTO @r EXEC ops.sp_validacion_entrada_avisar @c, @m OUTPUT, @solo_prueba = 1;
SELECT @rs = CONCAT(CASE WHEN ASUNTO LIKE N'%Actualización detenida%' THEN 1 ELSE 0 END,
                    CASE WHEN CUERPO_HTML LIKE N'%SALDO[_]ACTUAL%' THEN 1 ELSE 0 END,
                    CASE WHEN CUERPO_HTML LIKE N'%ops.sp[_]actualizacion[_]486 @fecha = ''2030-02-04''%' THEN 1 ELSE 0 END) FROM @r;
EXEC pru.sp_igual N'LAYOUT ACT: el correo trae el encabezado nuevo y el comando de la actualización', N'111', @rs;
DECLARE @lc TABLE (ARCHIVO VARCHAR(50), CAMPO SYSNAME, PATRON_ANTES NVARCHAR(200), PATRON_NUEVO NVARCHAR(200), ACTIVO BIT,
                   ULTIMO_ARCHIVO DATETIME2(0), EN_EL_ULTIMO_ARCHIVO NVARCHAR(MAX));
INSERT INTO @lc EXEC cfg.sp_layout_cambiar 'SALDOS_TDC', 'SDO_ACT', N'SALDO_ACTUAL';
DECLARE @c2 INT, @n INT;
EXEC ops.sp_corrida_iniciar '486', 'ACT', '2030-02-05', NULL, @c2 OUTPUT;
SET @err = 0;
BEGIN TRY
    EXEC ops.sp_cargar_proceso @c2, @n OUTPUT;
END TRY
BEGIN CATCH
    SET @err = ERROR_NUMBER();
END CATCH;
EXEC ops.sp_corrida_finalizar @c2, 'CANCELADA', N'Prueba: actualización con la matriz corregida';
SET @rs = CONCAT((SELECT PATRON_NUEVO FROM @lc), '|', @err, '|', (SELECT ESTATUS FROM ops.ARCHIVO_CARGADO WHERE ID_CORRIDA = @c2 AND CODIGO = 'SALDOS_TDC'));
EXEC pru.sp_igual N'LAYOUT ACT: con la matriz corregida la carga pasa', N'SALDO[_]ACTUAL|0|CARGADO', @rs;
UPDATE c SET PATRON_ENCABEZADO = N'SALDO'
FROM cfg.ARCHIVO_COLUMNA c JOIN cfg.ARCHIVO a ON a.ID_ARCHIVO = c.ID_ARCHIVO WHERE a.CODIGO = 'SALDOS_TDC' AND c.CAMPO_DESTINO = 'SDO_ACT';
UPDATE c SET EDITADO_POR = NULL, FE_EDICION = NULL
FROM cfg.ARCHIVO_COLUMNA c JOIN cfg.ARCHIVO a ON a.ID_ARCHIVO = c.ID_ARCHIVO WHERE a.CODIGO = 'SALDOS_TDC' AND c.CAMPO_DESTINO = 'SDO_ACT';
UPDATE cfg.ARCHIVO SET RUTA = @ruta_act WHERE CLIENTE = '486' AND PROCESO = 'ACT';
GO

/* Volumen contra la última carga buena: una corrida OK ficticia de TDC con 4 renglones y un archivo con 1 */
DECLARE @a INT, @v INT, @ida INT = (SELECT ID_ARCHIVO FROM cfg.ARCHIVO WHERE CLIENTE = '486' AND CODIGO = 'MAESTRA_TDC'), @rs NVARCHAR(4000);
EXEC ops.sp_corrida_iniciar '486', 'ASIG', '2030-02-03', NULL, @a OUTPUT;
INSERT INTO ops.ARCHIVO_CARGADO (ID_CORRIDA, ID_ARCHIVO, CODIGO, RUTA, LEIDOS, INSERTADOS, RECHAZADOS, ESTATUS) VALUES (@a, @ida, 'MAESTRA_TDC', N'prueba', 4, 4, 0, 'CARGADO');
EXEC ops.sp_corrida_finalizar @a, 'OK', N'Prueba de volumen: carga buena anterior';
EXEC ops.sp_corrida_iniciar '486', 'ASIG', '2030-02-03', NULL, @v OUTPUT;
DROP TABLE IF EXISTS stg.RAW_PRUEBA_VOL;
CREATE TABLE stg.RAW_PRUEBA_VOL (ID INT IDENTITY(1,1), c001 NVARCHAR(4000));
INSERT INTO stg.RAW_PRUEBA_VOL (c001) VALUES (N'ACC_NUM'), (N'1000000001');
CREATE TABLE #map (CAMPO SYSNAME, POS INT);
INSERT INTO #map VALUES ('RIESGO', 1);
EXEC ops.sp_validar_datos_archivo @v, @ida, N'stg.RAW_PRUEBA_VOL', 1;
SET @rs = (SELECT CONCAT(CAST(DETIENE AS INT), '|', PCT, '|', EJEMPLOS) FROM ops.VALIDACION_ENTRADA WHERE ID_CORRIDA = @v AND TIPO = 'VOLUMEN');
EXEC ops.sp_corrida_finalizar @v, 'CANCELADA', N'Prueba de volumen';
UPDATE ops.CORRIDA SET ESTATUS = 'CANCELADA' WHERE ID_CORRIDA = @a;     -- ya no cuenta como carga buena
DROP TABLE stg.RAW_PRUEBA_VOL;
EXEC pru.sp_igual N'DATOS: volumen fuera de rango contra la última carga buena detiene', N'1|25.00|Trae 1 renglones; la última carga buena trajo 4', @rs;
GO

/* ---------------------------------------------------------------------
   Ladas válidas (19/11): cfg.PHNVAL (copia de PHNVAL de CYBER) filtra los teléfonos, y ops.sp_phnval_actualizar la renueva
   --------------------------------------------------------------------- */
DECLARE @idl INT = (SELECT MAX(ID_CORRIDA) FROM ops.CORRIDA WHERE CLIENTE = '486' AND PROCESO = 'ASIG' AND ESTATUS = 'OK'),
        @rs NVARCHAR(4000), @esp NVARCHAR(400), @antes INT, @lada VARCHAR(10), @lon INT, @con_lada INT, @err NVARCHAR(4000), @n0 INT;
SET @rs = CONCAT((SELECT COUNT(*) FROM cfg.PHNVAL), '|',
                 (SELECT COUNT(*) FROM cfg.PHNVAL WHERE (VTARECOD = '0155' AND VTLENGTH = 8) OR (VTARECOD = '045' AND VTLENGTH = 10) OR (VTARECOD = '01222' AND VTLENGTH = 7)));
EXEC pru.sp_igual N'LADAS: la semilla trae las ladas de PHNVAL (459 lada + longitud: 0155/8, 045/10, 01222/7…)', N'459|3', @rs;

/* Se quita de cfg.PHNVAL la lada más usada en la corrida: sus teléfonos ya no van a CYBER */
EXEC ops.sp_telefonos @idl;
SET @antes = (SELECT COUNT(*) FROM ops.TELEFONO WHERE ID_CORRIDA = @idl);
SELECT TOP (1) @lada = AREA, @lon = LEN(TELEFONO), @con_lada = COUNT(*) FROM ops.TELEFONO WHERE ID_CORRIDA = @idl GROUP BY AREA, LEN(TELEFONO) ORDER BY COUNT(*) DESC, AREA;
SELECT * INTO #ph FROM cfg.PHNVAL;
DELETE FROM cfg.PHNVAL WHERE VTARECOD = @lada AND VTLENGTH = @lon;
EXEC ops.sp_telefonos @idl;
SET @rs = CONCAT((SELECT COUNT(*) FROM ops.TELEFONO WHERE ID_CORRIDA = @idl), '|',
                 (SELECT COUNT(*) FROM ops.TELEFONO WHERE ID_CORRIDA = @idl AND AREA = @lada AND LEN(TELEFONO) = @lon), '|',
                 CASE WHEN (SELECT TOP (1) MENSAJE FROM ops.BITACORA WHERE ID_CORRIDA = @idl AND PASO = 'TELEFONOS' ORDER BY ID DESC)
                           LIKE CONCAT(N'%lada no válida (PHNVAL): ', @con_lada, N'%') THEN 1 ELSE 0 END);
SET @esp = CONCAT(@antes - @con_lada, '|0|1');
EXEC pru.sp_igual N'LADAS: los teléfonos con lada y longitud fuera de cfg.PHNVAL no van al SCBTEL ni a la remesa', @esp, @rs;

/* Con TEL_VALIDAR_LADA = 0 vuelven todos */
UPDATE cfg.PARAMETRO SET VALOR = '0' WHERE CLIENTE = '486' AND CLAVE = 'TEL_VALIDAR_LADA';
EXEC ops.sp_telefonos @idl;
SET @rs = CAST((SELECT COUNT(*) FROM ops.TELEFONO WHERE ID_CORRIDA = @idl) AS NVARCHAR(20));
SET @esp = CAST(@antes AS NVARCHAR(20));
EXEC pru.sp_igual N'LADAS: TEL_VALIDAR_LADA = 0 no filtra', @esp, @rs;
UPDATE cfg.PARAMETRO SET VALOR = '1' WHERE CLIENTE = '486' AND CLAVE = 'TEL_VALIDAR_LADA';

/* Actualización mensual simulada: la de CYBER trae una lada nueva, ya no trae la que quitamos de la copia… */
TRUNCATE TABLE stg.CYBER_PHNVAL;
INSERT INTO stg.CYBER_PHNVAL (VTCOMUNA, VTARECOD, VTLENGTH)
SELECT VTCOMUNA, VTARECOD, CAST(VTLENGTH AS NVARCHAR(10)) FROM #ph WHERE NOT (VTARECOD = '0155' AND VTLENGTH = 8)
UNION ALL SELECT N'PRUEBA', N'09991', N'7'
UNION ALL SELECT N'REPETIDA', N'045', N'10'
UNION ALL SELECT N'SIN LONGITUD', N'09992', N'x';
SET @n0 = (SELECT COUNT(*) FROM cfg.PHNVAL);
EXEC ops.sp_phnval_actualizar @sin_bajar = 1, @solo_prueba = 1;
SET @rs = CONCAT((SELECT COUNT(*) FROM cfg.PHNVAL), '|',
                 (SELECT COUNT(*) FROM cfg.PHNVAL WHERE VTARECOD = '09991'), (SELECT COUNT(*) FROM cfg.PHNVAL WHERE VTARECOD = '0155' AND VTLENGTH = 8),
                 (SELECT COUNT(*) FROM cfg.PHNVAL WHERE VTARECOD = '09992'), (SELECT COUNT(*) FROM cfg.PHNVAL WHERE VTARECOD = @lada AND VTLENGTH = @lon), '|',
                 (SELECT TOP (1) CONCAT(ESTATUS, ':', ALTAS, ':', BAJAS) FROM cfg.PHNVAL_CARGA ORDER BY ID DESC));
DECLARE @es0155 BIT = CASE WHEN @lada = '0155' AND @lon = 8 THEN 1 ELSE 0 END;
SET @esp = CONCAT((SELECT COUNT(*) FROM #ph), '|100', 1 - @es0155, '|OK:', 2 - @es0155, ':', 1 - @es0155);
EXEC pru.sp_igual N'LADAS: la actualización mensual agrega lo nuevo, quita lo que ya no está y descarta repetidos y renglones sin longitud', @esp, @rs;

/* …y si CYBER llega casi vacía no se toca la copia, queda ERROR y el error sube (el job falla) */
TRUNCATE TABLE stg.CYBER_PHNVAL;
INSERT INTO stg.CYBER_PHNVAL (VTCOMUNA, VTARECOD, VTLENGTH) VALUES (N'DF', N'0155', N'8');
SET @n0 = (SELECT COUNT(*) FROM cfg.PHNVAL);
SET @err = NULL;
BEGIN TRY EXEC ops.sp_phnval_actualizar @sin_bajar = 1, @solo_prueba = 1; END TRY BEGIN CATCH SET @err = CAST(ERROR_NUMBER() AS NVARCHAR(10)); END CATCH;
SET @rs = CONCAT(@err, '|', CASE WHEN (SELECT COUNT(*) FROM cfg.PHNVAL) = @n0 THEN 1 ELSE 0 END, '|', (SELECT TOP (1) ESTATUS FROM cfg.PHNVAL_CARGA ORDER BY ID DESC));
EXEC pru.sp_igual N'LADAS: con menos de LADAS_MIN_FILAS no se toca cfg.PHNVAL (50472, ERROR)', N'50472|1|ERROR', @rs;

/* Se deja como estaba */
DELETE FROM cfg.PHNVAL;
INSERT INTO cfg.PHNVAL (VTARECOD, VTLENGTH, VTCOMUNA, FE_CARGA) SELECT VTARECOD, VTLENGTH, VTCOMUNA, FE_CARGA FROM #ph;
EXEC ops.sp_telefonos @idl;
GO

/* Gescar de teléfono erróneo (29/12): la primera vez solo registra los que ya había; después, solo los nuevos de cada cuenta */
DECLARE @ie INT = (SELECT MAX(ID_CORRIDA) FROM ops.CORRIDA WHERE CLIENTE = '486' AND PROCESO = 'ASIG' AND ESTATUS = 'OK'),
        @te NVARCHAR(4000), @cta VARCHAR(28) = (SELECT MIN(CUENTA2) FROM dat.DAT_486 WHERE CLIENTE = '486'), @t14 VARCHAR(40), @t15 VARCHAR(40), @t16 VARCHAR(40);
SELECT @t14 = TEL14, @t15 = TEL15, @t16 = TEL16 FROM dat.DAT_486 WHERE CUENTA2 = @cta;
DELETE FROM ops.TELEFONO_ERRONEO;
UPDATE dat.DAT_486 SET TEL14 = '55-12AB-1234' WHERE CUENTA2 = @cta;          -- ya estaba al encender el gescar
EXEC ops.sp_telefonos @ie;
SET @te = CONCAT((SELECT COUNT(*) FROM ops.TELEFONO_ERRONEO WHERE GESCAR = 1), '|',
                 (SELECT COUNT(*) FROM ops.TELEFONO_ERRONEO WHERE CUENTA2 = @cta AND TELEFONO = '5512AB1234' AND MOTIVO = 'FORMATO' AND GESCAR = 0), '|',
                 (SELECT COUNT(*) FROM ops.BITACORA WHERE ID_CORRIDA = @ie AND PASO = 'TELEFONOS ERRONEOS' AND ESTATUS = 'AVISO'));
UPDATE ops.TELEFONO_ERRONEO SET ID_CORRIDA = 0;                              -- como si fuera de una asignación anterior
UPDATE dat.DAT_486 SET TEL15 = '12 34', TEL16 = '0000000000' WHERE CUENTA2 = @cta;   -- llega un erróneo nuevo (y uno vacío, que no cuenta)
EXEC ops.sp_telefonos @ie;
EXEC ops.sp_generar_salida @ie, 'GESCAR_TEL_ERRONEO';
SET @te = CONCAT(@te, '|', (SELECT COUNT(*) FROM ops.TELEFONO_ERRONEO WHERE GESCAR = 1 AND ID_CORRIDA = @ie), '|',
                 (SELECT COUNT(*) FROM ops.SALIDA_LINEA WHERE ID_CORRIDA = @ie AND ARCHIVO = 'GESCAR_TEL_ERRONEO'), '|',
                 (SELECT TOP (1) CONCAT(DATALENGTH(LINEA) / 2, ':', LEFT(LINEA, 4), ':', RTRIM(SUBSTRING(LINEA, 4 + 1, 25)), ':', SUBSTRING(LINEA, 47, 3), ':',
                                        SUBSTRING(LINEA, 50, 4), ':', SUBSTRING(LINEA, 56, 8), ':', RTRIM(SUBSTRING(LINEA, 64, 56)))
                  FROM ops.SALIDA_LINEA WHERE ID_CORRIDA = @ie AND ARCHIVO = 'GESCAR_TEL_ERRONEO'));
DELETE FROM ops.SALIDA_LINEA WHERE ID_CORRIDA = @ie AND ARCHIVO = 'GESCAR_TEL_ERRONEO';
UPDATE dat.DAT_486 SET TEL14 = @t14, TEL15 = @t15, TEL16 = @t16 WHERE CUENTA2 = @cta;
DELETE FROM ops.TELEFONO_ERRONEO;
EXEC ops.sp_telefonos @ie;
DELETE FROM ops.TELEFONO_ERRONEO;
DELETE FROM ops.BITACORA WHERE ID_CORRIDA = @ie AND PASO = 'TELEFONOS ERRONEOS';
DECLARE @te_esp NVARCHAR(400) = CONCAT(N'0|1|1|1|1|119:2001:', @cta, N':000:RSR1:zzasg   :TELEFONO ERRONEO NO SUBE AL SISTEMA (1234)');
EXEC pru.sp_igual N'GESCAR TEL ERRÓNEO: la primera vez solo registra; después sale solo el nuevo, con los últimos 4 dígitos', @te_esp, @te;
GO

/* ---------------------------------------------------------------------
   Depuración de teléfonos por diferencia (TEL_DEPURACION = DIFERENCIA, 19/11): bandera 416 alrededor, foto de PHONE
   comparada con nuestros teléfonos, a CYBER solo lo que cambia, freno de inactivación, SCBTEL solo con los nuevos.
   --------------------------------------------------------------------- */
DECLARE @idt INT = (SELECT MAX(ID_CORRIDA) FROM ops.CORRIDA WHERE CLIENTE = '486' AND PROCESO = 'ASIG' AND ESTATUS = 'OK'),
        @rs NVARCHAR(4000), @n INT, @nv INT, @total INT, @esp NVARCHAR(4000), @err INT;
/* Al menos cinco teléfonos en esa asignación (para que haya nuevos) y sus scripts */
INSERT INTO ops.TELEFONO (ID_CORRIDA, CUENTA2, AREA, TELEFONO, TIPOTEL, CAMPO_DAT)
SELECT @idt, v.C, v.A, v.T, v.TT, v.CD
FROM (VALUES ('486-900001', '0155', '11112222', '1', 'TEL1'), ('486-900001', '045', '5511112222', '5', 'TEL4'),
             ('486-900002', '0155', '33334444', '1', 'TEL1'), ('486-900002', '045', '5533334444', '5', 'TEL2'),
             ('486-900003', '0155', '55556666', '1', 'TEL1')) v(C, A, T, TT, CD)
WHERE (SELECT COUNT(*) FROM ops.TELEFONO WHERE ID_CORRIDA = @idt) < 5
  AND NOT EXISTS (SELECT 1 FROM ops.TELEFONO x WHERE x.ID_CORRIDA = @idt AND x.CUENTA2 = v.C AND x.AREA = v.A AND x.TELEFONO = v.T);
IF NOT EXISTS (SELECT 1 FROM ops.CYBER_SCRIPT WHERE ID_CORRIDA = @idt AND SCRIPT = 'TEL_ACTUALIZA')
    INSERT INTO ops.CYBER_SCRIPT (ID_CORRIDA, SCRIPT, NUM, SENTENCIA)
    VALUES (@idt, 'TEL_ACTUALIZA', 1, N'EXECUTE RCVRY.JSP_TEL_REMESA_486_BANBAJ;'), (@idt, 'TEL_ACTUALIZA', 2, N'COMMIT;');
IF NOT EXISTS (SELECT 1 FROM ops.CYBER_SCRIPT WHERE ID_CORRIDA = @idt AND SCRIPT = 'TEL_BORRA')
    INSERT INTO ops.CYBER_SCRIPT (ID_CORRIDA, SCRIPT, NUM, SENTENCIA) VALUES (@idt, 'TEL_BORRA', 1, N'TRUNCATE TABLE RCVRY.JSP_TAB_TEL_REMESA_486;');
DELETE FROM ops.CYBER_SCRIPT WHERE ID_CORRIDA = @idt AND SCRIPT IN ('TEL_ACTIVA_BANDERA', 'TEL_INACTIVA_BANDERA', 'TEL_DEPURA');
DELETE FROM ops.TEL_DEPURA WHERE ID_CORRIDA = @idt;
DECLARE @pend TABLE (TIPO VARCHAR(10), CUENTA NVARCHAR(28), AREA NVARCHAR(10), TELEFONO NVARCHAR(20), VALOR NVARCHAR(200));
INSERT INTO @pend SELECT TIPO, CUENTA, AREA, TELEFONO, VALOR FROM ops.ARRIBO_PENDIENTE WHERE ID_CORRIDA = @idt;
SET @total = (SELECT COUNT(*) FROM ops.TELEFONO WHERE ID_CORRIDA = @idt);

/* Solo mostrar: la bandera se arma si la corrida no la tenía y envuelve todo */
UPDATE cfg.PARAMETRO SET VALOR = 'DIFERENCIA' WHERE CLIENTE = '486' AND CLAVE = 'TEL_DEPURACION';
DECLARE @pl TABLE (ID INT IDENTITY(1,1), SCRIPT VARCHAR(40), BLOQUE INT, PLSQL NVARCHAR(MAX));
INSERT INTO @pl (SCRIPT, BLOQUE, PLSQL) EXEC ops.sp_arribar_cyber @idt, 'TELEFONOS', @solo_mostrar = 1;
SET @rs = CONCAT((SELECT STRING_AGG(SCRIPT, ',') WITHIN GROUP (ORDER BY ID) FROM @pl), '|',
                 (SELECT COUNT(*) FROM @pl WHERE SCRIPT = 'TEL_ACTIVA_BANDERA' AND PLSQL LIKE N'%STATUS=1%id_proc=416;%rpt_log_cyber VALUES(416,1,%'), '|',
                 (SELECT COUNT(*) FROM @pl WHERE SCRIPT = 'TEL_INACTIVA_BANDERA' AND PLSQL LIKE N'%rpt_log_cyber VALUES(416,2,%STATUS=0%id_proc=416;%'), '|',
                 (SELECT COUNT(*) FROM @pl WHERE SCRIPT = 'TEL_BORRA' AND PLSQL LIKE N'%TRUNCATE TABLE RCVRY.JSP_TAB_TEL_DEPURA_486%'), '|',
                 (SELECT COUNT(*) FROM @pl WHERE SCRIPT = 'TEL_ACTUALIZA' AND PLSQL LIKE N'%RCVRY.JSP_TELEFONOS_DEPURA_486(416, 0, 0);%'), '|',
                 (SELECT COUNT(*) FROM ops.BITACORA WHERE ID_CORRIDA = @idt AND PASO = 'TEL DIFERENCIA'));
EXEC pru.sp_igual N'TEL DIFERENCIA: bandera 416 (RPT_LOG_CYBER_REG y RPT_LOG_CYBER) antes y después; store nuevo sobre JSP_TAB_TEL_DEPURA_486',
     N'TEL_ACTIVA_BANDERA,TEL_BORRA,TEL_ACTUALIZA,TEL_INACTIVA_BANDERA|1|1|1|1|0', @rs;

/* Foto de CYBER: t1 activo (igual), t2 inactivo (se activa), t3 inactivo de queja (no se toca), los demás no existen (nuevos);
   y de la misma cuenta, uno activo que ya no viene (se inactiva) y uno activo de queja que no viene (no se toca) */
DECLARE @t TABLE (RN INT, CUENTA2 VARCHAR(28), AREA VARCHAR(10), TELEFONO VARCHAR(20));
INSERT INTO @t SELECT ROW_NUMBER() OVER (ORDER BY CUENTA2, AREA, TELEFONO), CUENTA2, AREA, TELEFONO FROM ops.TELEFONO WHERE ID_CORRIDA = @idt;
TRUNCATE TABLE stg.CYBER_PHONE_FOTO;
INSERT INTO stg.CYBER_PHONE_FOTO (CUENTA, AREA, TELEFONO, ESTATUS, GESTOR)
SELECT CUENTA2 + N' ', AREA, TELEFONO, N'A', N'GESTOR1' FROM @t WHERE RN = 1
UNION ALL SELECT CUENTA2, AREA, TELEFONO, N'A', N'GESTOR2' FROM @t WHERE RN = 1                 -- repetido en PHONE: cuenta una vez
UNION ALL SELECT CUENTA2, AREA, TELEFONO, N'I', N'HIAS' FROM @t WHERE RN = 2
UNION ALL SELECT CUENTA2, AREA, TELEFONO, N'I', N'homs' FROM @t WHERE RN = 3
UNION ALL SELECT CUENTA2, N'0155', N'99990000', N'A', N'GESTOR1' FROM @t WHERE RN = 1
UNION ALL SELECT CUENTA2, N'0155', N'99990001', N'A', N'HOMS' FROM @t WHERE RN = 1;
UPDATE cfg.PARAMETRO SET VALOR = '100' WHERE CLIENTE = '486' AND CLAVE = 'TEL_DEPURA_MAX_INACTIVAR_PCT';   -- aquí se inactiva 1 de 2
EXEC ops.sp_tel_depura_calcular @idt, @sin_bajar = 1, @cambios = @n OUTPUT, @nuevos = @nv OUTPUT;
SET @rs = CONCAT(@n, '|', @nv, '|',
    (SELECT STRING_AGG(CONCAT(ACCION, ':', CNT), ',') WITHIN GROUP (ORDER BY ACCION) FROM (SELECT ACCION, COUNT(*) AS CNT FROM ops.TEL_DEPURA WHERE ID_CORRIDA = @idt GROUP BY ACCION) z), '|',
    (SELECT COUNT(*) FROM ops.TEL_DEPURA d JOIN @t x ON x.CUENTA2 = d.CUENTA2 AND x.AREA = d.AREA AND x.TELEFONO = d.TELEFONO WHERE d.ID_CORRIDA = @idt AND d.ACCION = 'A' AND x.RN = 2), '|',
    (SELECT COUNT(*) FROM ops.TEL_DEPURA WHERE ID_CORRIDA = @idt AND ACCION = 'I' AND TELEFONO = '99990000'), '|',
    (SELECT COUNT(*) FROM ops.TELEFONO WHERE ID_CORRIDA = @idt AND NUEVO = 1), '|',
    (SELECT COUNT(*) FROM ops.SALIDA_LINEA WHERE ID_CORRIDA = @idt AND ARCHIVO = 'SCBTEL'), '|',
    (SELECT COUNT(*) FROM ops.ARRIBO_PENDIENTE WHERE ID_CORRIDA = @idt AND TIPO = 'TELEFONO'), '|',
    (SELECT COUNT(*) FROM ops.CYBER_SCRIPT WHERE ID_CORRIDA = @idt AND SCRIPT = 'TEL_DEPURA'), '|',
    (SELECT SENTENCIA FROM ops.CYBER_SCRIPT WHERE ID_CORRIDA = @idt AND SCRIPT = 'TEL_ACTUALIZA' AND NUM = 1), '|',
    (SELECT TOP (1) ESTATUS FROM ops.BITACORA WHERE ID_CORRIDA = @idt AND PASO = 'TEL DIFERENCIA' ORDER BY ID DESC));
SET @esp = CONCAT(@total - 1, '|', @total - 3, '|A:1,I:1', CASE WHEN @total > 3 THEN CONCAT(',N:', @total - 3) ELSE N'' END, '|1|1|',
                  @total - 3, '|', @total - 3, '|', @total - 3, '|', @total - 1, '|EXECUTE RCVRY.JSP_TELEFONOS_DEPURA_486(416, ', @total - 1, ', 1);|OK');
EXEC pru.sp_igual N'TEL DIFERENCIA: solo lo que cambia (I, A, N), sin tocar quejas; SCBTEL y pendientes solo con los nuevos; store con esperados y quejas', @esp, @rs;

/* Lo que quedó en CYBER debe cuadrar con lo que mandamos */
EXEC ops.sp_tel_remesa_validar @idt, @conteo_cyber = @n, @depura = 1;
SET @err = 0;
BEGIN TRY
    SET @nv = @n + 1;
    EXEC ops.sp_tel_remesa_validar @idt, @conteo_cyber = @nv, @depura = 1;
END TRY
BEGIN CATCH
    SET @err = ERROR_NUMBER();
END CATCH;
SET @rs = CONCAT((SELECT COUNT(*) FROM ops.BITACORA WHERE ID_CORRIDA = @idt AND PASO = 'TEL REMESA VALIDADA' AND ESTATUS = 'OK' AND MENSAJE LIKE N'RCVRY.JSP_TAB_TEL_DEPURA_486:%'), '|', @err);
EXEC pru.sp_igual N'TEL DIFERENCIA: se valida JSP_TAB_TEL_DEPURA_486 contra los cambios antes del store', N'1|50776', @rs;

/* Freno: si se inactivaría más del tope, no se toca CYBER */
UPDATE cfg.PARAMETRO SET VALOR = '10' WHERE CLIENTE = '486' AND CLAVE = 'TEL_DEPURA_MAX_INACTIVAR_PCT';
TRUNCATE TABLE stg.CYBER_PHONE_FOTO;
INSERT INTO stg.CYBER_PHONE_FOTO (CUENTA, AREA, TELEFONO, ESTATUS, GESTOR)
SELECT CUENTA2, AREA, TELEFONO, N'A', N'GESTOR1' FROM @t WHERE RN = 1
UNION ALL SELECT CUENTA2, N'0155', N'99990000', N'A', N'GESTOR1' FROM @t WHERE RN = 1;
SET @err = 0;
BEGIN TRY
    EXEC ops.sp_tel_depura_calcular @idt, @sin_bajar = 1, @cambios = @n OUTPUT, @nuevos = @nv OUTPUT;
END TRY
BEGIN CATCH
    SET @err = ERROR_NUMBER();
END CATCH;
SET @rs = CONCAT(@err, '|', (SELECT TOP (1) ESTATUS FROM ops.BITACORA WHERE ID_CORRIDA = @idt AND PASO = 'TEL DIFERENCIA' ORDER BY ID DESC));
UPDATE cfg.PARAMETRO SET VALOR = '30' WHERE CLIENTE = '486' AND CLAVE = 'TEL_DEPURA_MAX_INACTIVAR_PCT';
EXEC pru.sp_igual N'TEL DIFERENCIA: si se inactivaría más de TEL_DEPURA_MAX_INACTIVAR_PCT, se detiene', N'50779|ERROR', @rs;

/* Se deja como estaba: modo ACTUAL (bandera y remesa completa), SCBTEL completo y los pendientes originales */
UPDATE cfg.PARAMETRO SET VALOR = 'ACTUAL' WHERE CLIENTE = '486' AND CLAVE = 'TEL_DEPURACION';
TRUNCATE TABLE stg.CYBER_PHONE_FOTO;
DELETE FROM ops.TEL_DEPURA WHERE ID_CORRIDA = @idt;
DELETE FROM ops.CYBER_SCRIPT WHERE ID_CORRIDA = @idt AND SCRIPT = 'TEL_DEPURA';
UPDATE ops.TELEFONO SET NUEVO = NULL WHERE ID_CORRIDA = @idt;
EXEC ops.sp_generar_salida @idt, 'SCBTEL';
DELETE FROM ops.ARRIBO_PENDIENTE WHERE ID_CORRIDA = @idt;
INSERT INTO ops.ARRIBO_PENDIENTE (ID_CORRIDA, TIPO, CUENTA, AREA, TELEFONO, VALOR) SELECT @idt, TIPO, CUENTA, AREA, TELEFONO, VALOR FROM @pend;
DELETE FROM @pl;
INSERT INTO @pl (SCRIPT, BLOQUE, PLSQL) EXEC ops.sp_arribar_cyber @idt, 'TELEFONOS', @solo_mostrar = 1;
SET @rs = CONCAT((SELECT SENTENCIA FROM ops.CYBER_SCRIPT WHERE ID_CORRIDA = @idt AND SCRIPT = 'TEL_ACTUALIZA' AND NUM = 1), '|',
                 (SELECT SENTENCIA FROM ops.CYBER_SCRIPT WHERE ID_CORRIDA = @idt AND SCRIPT = 'TEL_BORRA' AND NUM = 1), '|',
                 (SELECT TOP (1) SCRIPT FROM @pl ORDER BY ID), '|', (SELECT TOP (1) SCRIPT FROM @pl ORDER BY ID DESC), '|',
                 (SELECT COUNT(*) FROM ops.SALIDA_LINEA WHERE ID_CORRIDA = @idt AND ARCHIVO = 'SCBTEL'));
SET @esp = CONCAT(N'EXECUTE RCVRY.JSP_TEL_REMESA_486_BANBAJ;|TRUNCATE TABLE RCVRY.JSP_TAB_TEL_REMESA_486;|TEL_ACTIVA_BANDERA|TEL_INACTIVA_BANDERA|', @total);
EXEC pru.sp_igual N'TEL ACTUAL: remesa completa y store de hoy, también con la bandera; SCBTEL con todos', @esp, @rs;
GO

/* ---------------------------------------------------------------------
   Vistas de usuarios (18/11): tabla de AEM con su mapeo, MIS con una columna de la base maestra,
   datos de CYBER simulados (stg.CYBER_DAT_486 con @sin_bajar), avisos, error de CYBER y accesos.
   --------------------------------------------------------------------- */
DECLARE @idv INT = (SELECT MAX(ID_CORRIDA) FROM ops.CORRIDA WHERE CLIENTE = '486' AND ESTATUS = 'OK'), @rs NVARCHAR(4000), @err NVARCHAR(4000), @llave_m NVARCHAR(200);
DROP TABLE IF EXISTS stg.CYBER_DAT_486;
CREATE TABLE stg.CYBER_DAT_486 (CUENTA NVARCHAR(60) NULL, ESTATUS NVARCHAR(400) NULL, ABAN_SR NVARCHAR(400) NULL);
INSERT INTO stg.CYBER_DAT_486 (CUENTA, ESTATUS, ABAN_SR)
SELECT CUENTA2 + '  ', N'CD ', N'7' FROM dat.DAT_486 WHERE CUENTA2 IS NOT NULL
UNION ALL SELECT N'486-999999999', N'XX', N'1';
/* MIS: una columna del DAT, un encabezado que sí trae la base maestra y otro que no */
/* Las cuentas TDC del DAT con un renglón de la base maestra (el escenario ya no tiene sus cuentas originales;
   si ya no queda ningún renglón guardado, uno con los encabezados de la base de prueba) */
DECLARE @datos_m NVARCHAR(MAX) = ISNULL((SELECT TOP (1) DATOS FROM dat.BASE_MAESTRA_CUENTA WHERE CLIENTE = '486' AND CODIGO = 'MAESTRA_TDC'),
                                        N'{"ACC_NUM":"1000000001","NAME2":"CLIENTE PRUEBA UNO","Tipo de TDC":"CLASICA","GARANTIZADA":"0"}');
INSERT INTO dat.BASE_MAESTRA_CUENTA (CLIENTE, CODIGO, LLAVE, ID_CORRIDA, DATOS)
SELECT '486', 'MAESTRA_TDC', LTRIM(RTRIM(d.RIESGO)), @idv, @datos_m
FROM dat.DAT_486 d
WHERE d.SEGMENTO2 = 'TDC' AND NULLIF(LTRIM(RTRIM(d.RIESGO)), '') IS NOT NULL
  AND NOT EXISTS (SELECT 1 FROM dat.BASE_MAESTRA_CUENTA m WHERE m.CLIENTE = '486' AND m.CODIGO = 'MAESTRA_TDC' AND m.LLAVE = LTRIM(RTRIM(d.RIESGO)));
SET @llave_m = (SELECT TOP (1) j.[key] FROM dat.BASE_MAESTRA_CUENTA m CROSS APPLY OPENJSON(m.DATOS) j
                WHERE m.CLIENTE = '486' AND m.CODIGO = 'MAESTRA_TDC' AND NULLIF(LTRIM(j.value), N'') IS NOT NULL ORDER BY j.[key]);
UPDATE cfg.VISTA_USUARIO SET ACTIVO = 1 WHERE CLIENTE = '486' AND VISTA = 'MIS';
EXEC cfg.sp_vista_columna_alta 'MIS', N'CUENTA', 'DAT', N'CUENTA2';
EXEC cfg.sp_vista_columna_alta 'MIS', N'DATO_MAESTRA', 'MAESTRA', @llave_m;
INSERT INTO cfg.VISTA_COLUMNA (CLIENTE, VISTA, ORDEN, ENCABEZADO, ORIGEN, CAMPO) VALUES ('486', 'MIS', 99, N'NO_LLEGA', 'MAESTRA', N'NO_EXISTE_XYZ');
SET @err = NULL;
BEGIN TRY EXEC cfg.sp_vista_columna_alta 'MIS', N'MALA', 'DAT', N'NO_EXISTE'; END TRY BEGIN CATCH SET @err = CAST(ERROR_NUMBER() AS NVARCHAR(10)); END CATCH;
EXEC pru.sp_igual N'VISTAS: alta de columna revisa que el campo exista en el DAT', N'50837', @err;

EXEC ops.sp_vistas_usuario_refrescar @idv, 'VISTAS PRUEBA', @sin_ejecutar = 1, @sin_bajar = 1, @forzar = 1, @solo_prueba = 1;
SET @rs = (SELECT STRING_AGG(CONCAT(PASO, ': ', LEFT(MENSAJE, 600)), ' || ') FROM ops.BITACORA WHERE ID_CORRIDA = @idv AND ESTATUS = 'ERROR' AND PASO IN ('VISTAS PRUEBA', 'DAT CYBER', 'VISTA USUARIO'));
IF @rs IS NOT NULL PRINT CONCAT(N'FALLA vistas: ', @rs);
GO
DECLARE @idv INT = (SELECT MAX(ID_CORRIDA) FROM ops.CORRIDA WHERE CLIENTE = '486' AND ESTATUS = 'OK'), @rs NVARCHAR(4000), @err NVARCHAR(4000);

SET @rs = (SELECT STRING_AGG(c.name, ',') WITHIN GROUP (ORDER BY c.column_id) FROM sys.columns c WHERE c.object_id = OBJECT_ID('aem.DAT_486'));
EXEC pru.sp_igual N'VISTAS: aem.DAT_486 con los encabezados del mapeo, en orden',
     N'GRUPO,CUENTA,CLIENTE,FOLIO,NOMBRE1,PVS,SDO_ACT,ESTATUS_CYBER,FE_ASIG,ESTADO,ABANDONO_SR,ETIQUETA03,ETIQUETA01,ETIQUETA02,ETIQUETA50,ETIQUETA04,CAPITAL,SALDO01,SALDO02,SALDO03,ETIQUETA06', @rs;
SET @rs = CONCAT(
    (SELECT COUNT(*) FROM aem.DAT_486), '|', (SELECT COUNT(*) FROM dat.DAT_486), '|',
    (SELECT COUNT(*) FROM aem.DAT_486 WHERE ESTATUS_CYBER = N'CD' AND ABANDONO_SR = N'7' AND GRUPO = 1), '|',
    (SELECT COUNT(*) FROM aem.DAT_486 WHERE DATALENGTH(NOMBRE1) <> DATALENGTH(LTRIM(RTRIM(NOMBRE1))) OR LEFT(NOMBRE1, 1) = ' '), '|',
    (SELECT COUNT(*) FROM aem.DAT_486 a JOIN dat.DAT_486 d ON d.CUENTA2 = a.CUENTA WHERE ISNULL(a.SDO_ACT, -1) = ISNULL(d.SDO_ACT, -1) AND ISNULL(a.FE_ASIG, '19000101') = ISNULL(d.FE_ASIG, '19000101')), '|',
    (SELECT COUNT(*) FROM dat.CYBER_DAT WHERE CLIENTE = '486'));
SET @err = CONCAT((SELECT COUNT(*) FROM dat.DAT_486), '|', (SELECT COUNT(*) FROM dat.DAT_486), '|', (SELECT COUNT(*) FROM dat.DAT_486 WHERE CUENTA2 IS NOT NULL), '|0|',
                  (SELECT COUNT(*) FROM dat.DAT_486 WHERE CUENTA2 IS NOT NULL), '|', (SELECT COUNT(*) FROM dat.DAT_486 WHERE CUENTA2 IS NOT NULL) + 1);
EXEC pru.sp_igual N'VISTAS: todas las cuentas del DAT, datos de CYBER recortados, textos recortados, importes y fechas como en el DAT', @err, @rs;

SET @rs = CONCAT(
    (SELECT STRING_AGG(c.name, ',') WITHIN GROUP (ORDER BY c.column_id) FROM sys.columns c WHERE c.object_id = OBJECT_ID('mis.DAT_486')), '|',
    CASE WHEN (SELECT COUNT(*) FROM mis.DAT_486 WHERE DATO_MAESTRA IS NOT NULL) > 0 THEN 1 ELSE 0 END, '|',
    (SELECT COUNT(*) FROM mis.DAT_486 WHERE NO_LLEGA IS NOT NULL), '|',
    (SELECT TOP (1) ESTATUS FROM ops.BITACORA WHERE ID_CORRIDA = @idv AND PASO = 'VISTA USUARIO' AND MENSAJE LIKE N'MIS:%' ORDER BY ID DESC), '|',
    CASE WHEN (SELECT TOP (1) MENSAJE FROM ops.BITACORA WHERE ID_CORRIDA = @idv AND PASO = 'VISTA USUARIO' AND MENSAJE LIKE N'MIS:%' ORDER BY ID DESC) LIKE N'%NO_LLEGA: la base maestra no trae el encabezado NO_EXISTE_XYZ%' THEN 1 ELSE 0 END, '|',
    (SELECT TOP (1) ESTATUS FROM ops.BITACORA WHERE ID_CORRIDA = @idv AND PASO = 'VISTAS PRUEBA' ORDER BY ID DESC), '|',
    CASE WHEN OBJECT_ID('aem.RETIROS_HOY') IS NOT NULL THEN 1 ELSE 0 END, CASE WHEN OBJECT_ID('mis.RETIROS_HOY') IS NULL THEN 1 ELSE 0 END);
EXEC pru.sp_igual N'VISTAS: MIS toma la base maestra; el encabezado que no existe queda vacío con aviso; RETIROS_HOY solo para AEM',
     N'CUENTA,DATO_MAESTRA,NO_LLEGA|1|0|AVISO|1|AVISO|11', @rs;

/* Retiros del día: lo mismo que dice el histórico (cuenta CYBER, retiros de ACT y ASIG de hoy, sin cierres por reasignación) */
SET @rs = CONCAT((SELECT COUNT(*) FROM aem.RETIROS_HOY), '|',
    (SELECT COUNT(DISTINCT h.CUENTA2) FROM dat.HISTORIA_FOLIO h JOIN ops.CORRIDA c ON c.ID_CORRIDA = h.ID_CORRIDA_BAJA
     WHERE h.CLIENTE = '486' AND h.ESTATUS = 'B' AND c.PROCESO IN ('ACT', 'ASIG') AND c.FECHA_PROCESO = CAST(SYSDATETIME() AS DATE)
       AND ISNULL(h.MOTIVO_BAJA, '') <> 'CIERRE POR REASIGNACION'), '|',
    (SELECT STRING_AGG(c.name, ',') FROM sys.columns c WHERE c.object_id = OBJECT_ID('aem.RETIROS_HOY')));
SET @err = CONCAT(SUBSTRING(@rs, 1, CHARINDEX('|', @rs) - 1), '|', SUBSTRING(@rs, 1, CHARINDEX('|', @rs) - 1), '|CUENTA');
EXEC pru.sp_igual N'VISTAS: RETIROS_HOY = retiros de hoy del histórico, solo la cuenta', @err, @rs;

/* Base maestra por cuenta: hay renglones y ninguno de una corrida revertida */
SET @rs = CONCAT(CASE WHEN EXISTS (SELECT 1 FROM dat.BASE_MAESTRA_CUENTA WHERE CLIENTE = '486') THEN 1 ELSE 0 END, '|',
    (SELECT COUNT(*) FROM dat.BASE_MAESTRA_CUENTA m JOIN ops.CORRIDA c ON c.ID_CORRIDA = m.ID_CORRIDA WHERE c.ESTATUS = 'REVERTIDA' OR c.REVERTIDA_AUTO = 1));
EXEC pru.sp_igual N'VISTAS: último renglón de la base maestra por cuenta, sin corridas revertidas', N'1|0', @rs;

/* Sin servidor vinculado: la bajada falla, la tabla se arma con lo último de CYBER y queda aviso; no se ejecuta ningún store */
DELETE FROM ops.CYBER_SCRIPT WHERE ID_CORRIDA = @idv AND SCRIPT = 'DAT_CYBER';
EXEC ops.sp_vistas_usuario_refrescar @idv, 'VISTAS PRUEBA 2', @forzar = 1, @solo_prueba = 1;
SET @rs = CONCAT(
    (SELECT TOP (1) ESTATUS FROM ops.BITACORA WHERE ID_CORRIDA = @idv AND PASO = 'DAT CYBER' ORDER BY ID DESC), '|',
    (SELECT TOP (1) ESTATUS FROM ops.BITACORA WHERE ID_CORRIDA = @idv AND PASO = 'VISTAS PRUEBA 2' ORDER BY ID DESC), '|',
    (SELECT COUNT(*) FROM ops.CYBER_SCRIPT WHERE ID_CORRIDA = @idv AND SCRIPT = 'DAT_CYBER'), '|',
    CASE WHEN (SELECT COUNT(*) FROM aem.DAT_486 WHERE ESTATUS_CYBER = N'CD') = (SELECT COUNT(*) FROM dat.DAT_486 WHERE CUENTA2 IS NOT NULL) THEN 1 ELSE 0 END);
EXEC pru.sp_igual N'VISTAS: si CYBER falla se arma con lo último que bajó, con aviso; no se ejecuta PROC_DAT_486', N'ERROR|AVISO|0|1', @rs;

/* La consulta a Oracle: ESTATUS de DELQMST y ABAN_SR de RPT_DAT_486_1, sin store ni ACTFIL */
DECLARE @q NVARCHAR(MAX);
EXEC ops.sp_dat_cyber_bajar @idv, @sin_bajar = 1, @solo_mostrar = 1, @consulta = @q OUTPUT;
SET @rs = CONCAT(CASE WHEN @q LIKE N'select d.dmacct, r.ABAN_SR as ABAN_SR, d.DMACRC2 as ESTATUS from RCVRY.delqmst d left join RCVRY.rpt_dat_486_1 r on r.cuenta = d.dmacct where d.dmacctg = ''1'' and d.dmcompany = ''486'' and d.dmstatus is null' THEN 1 ELSE 0 END, '|',
                 CASE WHEN @q LIKE N'%actfil%' OR @q LIKE N'%PROC_DAT%' OR @q LIKE N'%uda1%' THEN 1 ELSE 0 END);
IF @rs NOT LIKE N'1|%' PRINT CONCAT(N'CONSULTA: ', @q);
EXEC pru.sp_igual N'VISTAS: ESTATUS sale de DELQMST.DMACRC2 y ABAN_SR de RPT_DAT_486_1 (sin store, sin ACTFIL)', N'1|0', @rs;
/* La tabla de ABAN_SR es un parámetro (por si después se toma de otra) */
UPDATE cfg.PARAMETRO SET VALOR = 'RCVRY.OTRA_TABLA' WHERE CLIENTE = '486' AND CLAVE = 'CYBER_TABLA_ABANDONO';
UPDATE cfg.PARAMETRO SET VALOR = 'DMACCT' WHERE CLIENTE = '486' AND CLAVE = 'CYBER_LLAVE_ABANDONO';
EXEC ops.sp_dat_cyber_bajar @idv, @sin_bajar = 1, @solo_mostrar = 1, @consulta = @q OUTPUT;
SET @rs = CASE WHEN @q LIKE N'%left join RCVRY.OTRA_TABLA r on r.DMACCT = d.dmacct%' THEN N'1' ELSE N'0' END;
UPDATE cfg.PARAMETRO SET VALOR = 'RCVRY.X;drop' WHERE CLIENTE = '486' AND CLAVE = 'CYBER_TABLA_ABANDONO';
SET @err = NULL;
BEGIN TRY EXEC ops.sp_dat_cyber_bajar @idv, @sin_bajar = 1, @solo_mostrar = 1, @consulta = @q OUTPUT; END TRY BEGIN CATCH SET @err = CAST(ERROR_NUMBER() AS NVARCHAR(10)); END CATCH;
SET @rs = CONCAT(@rs, '|', @err);
UPDATE cfg.PARAMETRO SET VALOR = 'RCVRY.RPT_DAT_486_1' WHERE CLIENTE = '486' AND CLAVE = 'CYBER_TABLA_ABANDONO';
UPDATE cfg.PARAMETRO SET VALOR = 'CUENTA' WHERE CLIENTE = '486' AND CLAVE = 'CYBER_LLAVE_ABANDONO';
EXEC pru.sp_igual N'VISTAS: la tabla y la columna de cuenta de ABAN_SR se cambian por parámetro (y se validan)', N'1|50831', @rs;
SET @err = NULL;
BEGIN TRY EXEC cfg.sp_vista_columna_alta 'MIS', N'X_CYBER', 'CYBER', N'NO_EXISTE'; END TRY BEGIN CATCH SET @err = CAST(ERROR_NUMBER() AS NVARCHAR(10)); END CATCH;
EXEC pru.sp_igual N'VISTAS: un campo de CYBER que no está en cfg.CYBER_CAMPO no se puede dar de alta', N'50838', @err;

/* Cambios después del refresco de la corrida (scripts de la actualización en CYBER, retiro a mano, pagos ya en CYBER):
   sin refresco previo no hace nada (el orquestador lo hace al final); con refresco previo, AEM y MIS ven el cambio */
DECLARE @tc_folio VARCHAR(30) = (SELECT TOP (1) FOLIO FROM aem.DAT_486 ORDER BY FOLIO), @tc_nom NVARCHAR(200), @tc1 INT, @tc2 NVARCHAR(10);
SET @tc_nom = (SELECT TOP (1) NOMBRE1 FROM dat.DAT_486 WHERE FOLIO = @tc_folio);
UPDATE cfg.PARAMETRO SET VALOR = '1' WHERE CLIENTE = '486' AND CLAVE = 'VISTAS_USUARIO';
DELETE FROM ops.BITACORA WHERE ID_CORRIDA = @idv AND PASO IN ('VISTAS USUARIO', 'VISTAS USUARIO PAGOS');
UPDATE dat.DAT_486 SET NOMBRE1 = 'NOMBRE TRAS CAMBIO' WHERE FOLIO = @tc_folio;
EXEC ops.sp_vistas_usuario_tras_cambio @idv, 'VISTAS USUARIO PAGOS', @sin_bajar = 1, @solo_prueba = 1;
SET @tc1 = (SELECT COUNT(*) FROM ops.BITACORA WHERE ID_CORRIDA = @idv AND PASO = 'VISTAS USUARIO PAGOS');
EXEC ops.sp_log @idv, 'VISTAS USUARIO', 'OK', NULL, N'Refresco de la corrida (prueba)';
EXEC ops.sp_vistas_usuario_tras_cambio @idv, 'VISTAS USUARIO PAGOS', @sin_bajar = 1, @solo_prueba = 1;
SET @tc2 = (SELECT TOP (1) ESTATUS FROM ops.BITACORA WHERE ID_CORRIDA = @idv AND PASO = 'VISTAS USUARIO PAGOS' ORDER BY ID DESC);
SET @rs = CONCAT(@tc1, '|', IIF(@tc2 IN ('OK', 'AVISO'), 'REFRESCADO', ISNULL(@tc2, 'SIN PASO')), '|',
                 (SELECT COUNT(*) FROM aem.DAT_486 WHERE FOLIO = @tc_folio AND NOMBRE1 = 'NOMBRE TRAS CAMBIO'));
UPDATE dat.DAT_486 SET NOMBRE1 = @tc_nom WHERE FOLIO = @tc_folio;
DELETE FROM ops.BITACORA WHERE ID_CORRIDA = @idv AND PASO IN ('VISTAS USUARIO', 'VISTAS USUARIO PAGOS');
EXEC ops.sp_vistas_usuario_armar @idv;
UPDATE cfg.PARAMETRO SET VALOR = '0' WHERE CLIENTE = '486' AND CLAVE = 'VISTAS_USUARIO';
EXEC pru.sp_igual N'VISTAS: tras un cambio posterior (pagos en CYBER, scripts, retiro) se vuelven a refrescar; sin refresco previo no',
     N'0|REFRESCADO|1', @rs;

/* En un día con actualización y una o más asignaciones, cada corrida refresca las vistas una vez (la suya);
   repetir el refresco de la misma corrida no lo duplica */
DECLARE @vd_act INT = (SELECT MAX(ID_CORRIDA) FROM ops.CORRIDA WHERE CLIENTE = '486' AND PROCESO = 'ACT' AND ESTATUS = 'OK'),
        @vd_a1 INT, @vd_a2 INT;
SELECT @vd_a1 = MIN(ID_CORRIDA), @vd_a2 = MAX(ID_CORRIDA) FROM ops.CORRIDA WHERE CLIENTE = '486' AND PROCESO = 'ASIG' AND ESTATUS = 'OK';
UPDATE cfg.PARAMETRO SET VALOR = '1' WHERE CLIENTE = '486' AND CLAVE = 'VISTAS_USUARIO';
DELETE FROM ops.BITACORA WHERE ID_CORRIDA IN (@vd_act, @vd_a1, @vd_a2) AND PASO = 'VISTAS USUARIO';
EXEC ops.sp_vistas_usuario_refrescar @vd_act, @sin_bajar = 1, @solo_prueba = 1;   -- actualización
EXEC ops.sp_vistas_usuario_refrescar @vd_a1, @sin_bajar = 1, @solo_prueba = 1;    -- primera asignación
EXEC ops.sp_vistas_usuario_refrescar @vd_a2, @sin_bajar = 1, @solo_prueba = 1;    -- segunda asignación
EXEC ops.sp_vistas_usuario_refrescar @vd_a2, @sin_bajar = 1, @solo_prueba = 1;    -- la misma otra vez: no repite
SET @rs = CONCAT((SELECT COUNT(*) FROM ops.BITACORA WHERE ID_CORRIDA = @vd_act AND PASO = 'VISTAS USUARIO'), '|',
                 (SELECT COUNT(*) FROM ops.BITACORA WHERE ID_CORRIDA = @vd_a1 AND PASO = 'VISTAS USUARIO'), '|',
                 (SELECT COUNT(*) FROM ops.BITACORA WHERE ID_CORRIDA = @vd_a2 AND PASO = 'VISTAS USUARIO'), '|',
                 IIF(@vd_a1 <> @vd_a2, 'DOS ASIG', 'UNA ASIG'));
DELETE FROM ops.BITACORA WHERE ID_CORRIDA IN (@vd_act, @vd_a1, @vd_a2) AND PASO = 'VISTAS USUARIO';
UPDATE cfg.PARAMETRO SET VALOR = '0' WHERE CLIENTE = '486' AND CLAVE = 'VISTAS_USUARIO';
EXEC pru.sp_igual N'VISTAS: actualización y cada asignación del día refrescan una vez cada una; la misma corrida no repite',
     N'1|1|1|DOS ASIG', @rs;

/* Sin el parámetro no hace nada; con el paso ya OK no repite */
UPDATE cfg.PARAMETRO SET VALOR = '0' WHERE CLIENTE = '486' AND CLAVE = 'VISTAS_USUARIO';
EXEC ops.sp_vistas_usuario_refrescar @idv, 'VISTAS PRUEBA 3', @sin_ejecutar = 1, @sin_bajar = 1;
SET @rs = (SELECT CAST(COUNT(*) AS NVARCHAR(10)) FROM ops.BITACORA WHERE ID_CORRIDA = @idv AND PASO = 'VISTAS PRUEBA 3');
EXEC pru.sp_igual N'VISTAS: VISTAS_USUARIO = 0 no actualiza', N'0', @rs;
GO

/* Accesos: el login de AEM solo ve su esquema */
DECLARE @rs NVARCHAR(4000), @a NVARCHAR(100) = N'-', @b NVARCHAR(100) = N'-', @c NVARCHAR(100) = N'-', @n INT;
EXEC cfg.sp_vista_usuario_login 'AEM', 'pru_aem', N'Pru#Aem2026_x9';
EXECUTE AS LOGIN = 'pru_aem';
    BEGIN TRY SELECT @n = COUNT(*) FROM aem.DAT_486; SET @a = N'si'; END TRY BEGIN CATCH SET @a = N'no'; END CATCH;
    BEGIN TRY SELECT @n = COUNT(*) FROM aem.RETIROS_HOY; SET @a += N'si'; END TRY BEGIN CATCH SET @a += N'no'; END CATCH;
    BEGIN TRY SELECT @n = COUNT(*) FROM dat.DAT_486; SET @b = N'si'; END TRY BEGIN CATCH SET @b = N'no'; END CATCH;
    BEGIN TRY SELECT @n = COUNT(*) FROM mis.DAT_486; SET @c = N'si'; END TRY BEGIN CATCH SET @c = N'no'; END CATCH;
    BEGIN TRY SELECT @n = COUNT(*) FROM cfg.VISTA_COLUMNA; SET @c += N'si'; END TRY BEGIN CATCH SET @c += N'no'; END CATCH;
REVERT;
SET @rs = CONCAT(@a, '|', @b, '|', @c, '|', (SELECT LOGIN FROM cfg.VISTA_USUARIO WHERE CLIENTE = '486' AND VISTA = 'AEM'), '|',
                 CASE WHEN IS_ROLEMEMBER('rol_aem', 'pru_aem') = 1 THEN 1 ELSE 0 END);
EXEC pru.sp_igual N'VISTAS: el login de AEM ve aem.DAT_486 y aem.RETIROS_HOY, y no el DAT, MIS ni la configuración', N'sisi|no|nono|pru_aem|1', @rs;
DROP USER pru_aem;
DROP LOGIN pru_aem;
UPDATE cfg.VISTA_USUARIO SET LOGIN = NULL WHERE CLIENTE = '486' AND VISTA = 'AEM';
GO

/* ---------------------------------------------------------------------
   La semilla conserva lo que cambió el equipo (layout, catálogos, tolerancias).
   Va al final porque la semilla regresa los parámetros a los de fábrica. :r es de sqlcmd (CI).
   --------------------------------------------------------------------- */
DECLARE @lc TABLE (ARCHIVO VARCHAR(50), CAMPO SYSNAME, PATRON_ANTES NVARCHAR(200), PATRON_NUEVO NVARCHAR(200), ACTIVO BIT,
                   ULTIMO_ARCHIVO DATETIME2(0), EN_EL_ULTIMO_ARCHIVO NVARCHAR(MAX));
INSERT INTO @lc EXEC cfg.sp_layout_cambiar 'MAESTRA_HIPO', 'SALDO2', N'MONTO PLAZO NUEVO';
UPDATE cfg.VALIDACION_DATO SET PCT_MAX = 7 WHERE CLIENTE = '486' AND CODIGO = 'MAESTRA_TDC' AND CAMPO = 'TEL1' AND TIPO = 'TELEFONO';
DECLARE @k TABLE (CATALOGO VARCHAR(40), VALOR_ORIGEN NVARCHAR(200), VALOR_DESTINO NVARCHAR(200), ORDEN INT, ACTIVO BIT, ALTA_POR VARCHAR(10), USUARIO SYSNAME, FE_MOD DATETIME2(0));
INSERT INTO @k EXEC cfg.sp_catalogo_alta 'ESTATUS_TDC', N'VEN1', N'';
UPDATE cfg.CATALOGO SET VALOR_DESTINO = N'VENC' WHERE CLIENTE = '486' AND CATALOGO = 'ESTATUS_CONSUMO' AND VALOR_ORIGEN = N'VENCIDA';
GO
:r /tmp/ci_sql/Banbaj/90_semilla_486.sql
DECLARE @rs NVARCHAR(4000) = CONCAT(
    (SELECT CONCAT(c.PATRON_ENCABEZADO, ':', CASE WHEN c.EDITADO_POR IS NOT NULL THEN 1 ELSE 0 END) FROM cfg.ARCHIVO_COLUMNA c JOIN cfg.ARCHIVO a ON a.ID_ARCHIVO = c.ID_ARCHIVO
     WHERE a.CODIGO = 'MAESTRA_HIPO' AND c.CAMPO_DESTINO = 'SALDO2'), '|',
    (SELECT c.PATRON_ENCABEZADO FROM cfg.ARCHIVO_COLUMNA c JOIN cfg.ARCHIVO a ON a.ID_ARCHIVO = c.ID_ARCHIVO
     WHERE a.CODIGO = 'MAESTRA_TDC' AND c.CAMPO_DESTINO = 'SALDO2'), '|',
    (SELECT RUTA FROM cfg.ARCHIVO WHERE CLIENTE = '486' AND CODIGO = 'MAESTRA_TDC'), '|',
    (SELECT PCT_MAX FROM cfg.VALIDACION_DATO WHERE CLIENTE = '486' AND CODIGO = 'MAESTRA_TDC' AND CAMPO = 'TEL1' AND TIPO = 'TELEFONO'), '|',
    (SELECT ALTA_POR FROM cfg.CATALOGO WHERE CLIENTE = '486' AND CATALOGO = 'ESTATUS_TDC' AND VALOR_ORIGEN = N'VEN1'), '|',
    (SELECT VALOR_DESTINO FROM cfg.CATALOGO WHERE CLIENTE = '486' AND CATALOGO = 'ESTATUS_CONSUMO' AND VALOR_ORIGEN = N'VENCIDA'), '|',
    ISNULL(CAST(SESSION_CONTEXT(N'SEMILLA') AS NVARCHAR(10)), N'(nulo)'));
EXEC pru.sp_igual N'SEMILLA: conserva layout, carpeta, catálogos y tolerancias del equipo; lo no editado queda de fábrica',
     N'MONTO PLAZO NUEVO:1|MONTO A CUBRIR PLAZOS PAGO LIQUIDACION|/datos/asig/|7.00|EQUIPO|VENC|(nulo)', @rs;
SET @rs = CONCAT((SELECT CAST(ACTIVO AS INT) FROM cfg.VISTA_USUARIO WHERE CLIENTE = '486' AND VISTA = 'MIS'), '|',
                 (SELECT COUNT(*) FROM cfg.VISTA_COLUMNA WHERE CLIENTE = '486' AND VISTA = 'MIS'), '|',
                 (SELECT COUNT(*) FROM cfg.VISTA_COLUMNA WHERE CLIENTE = '486' AND VISTA = 'AEM'));
EXEC pru.sp_igual N'SEMILLA: conserva las vistas de usuarios que cambió el equipo (MIS activa con sus columnas, AEM con 21)', N'1|3|21', @rs;
GO

/* ---------------------------------------------------------------------
   LLAVE POR RIESGO, VALIDACIONES NUEVAS, ASIGNACIÓN POR SEGMENTO Y PRUEBAS DE ENTORNO (20/11)
   --------------------------------------------------------------------- */
DECLARE @rs NVARCHAR(4000), @err INT, @msg NVARCHAR(4000), @c INT, @f DATE, @n INT, @dat INT, @bra INT;
/* Carpetas de prueba (la prueba de la semilla deja la configuración de fábrica en lo no editado) */
UPDATE cfg.ARCHIVO SET RUTA = '/datos/asig/', PATRON_NOMBRE = REPLACE(PATRON_NOMBRE, '.csv', '%'), CODEPAGE = '' WHERE CLIENTE = '486' AND PROCESO = 'ASIG';
UPDATE cfg.ARCHIVO SET RUTA = '/datos/act_ok/', CODEPAGE = '' WHERE CLIENTE = '486' AND PROCESO = 'ACT';
UPDATE cfg.PARAMETRO SET VALOR = '0' WHERE CLIENTE = '486' AND CLAVE IN ('ARCHIVO_MIN_ESTABLE', 'ASIG_MIN_PCT_BASE_ANTERIOR');   -- ver Preparación

/* Pagos repetidos en el archivo (20000004, 500, dos veces): aviso */
SET @rs = CONCAT((SELECT COUNT(*) FROM ops.BITACORA WHERE PASO = 'ACT PAGOS REPETIDOS' AND ESTATUS = 'AVISO' AND REGISTROS = 1 AND MENSAJE NOT LIKE N'%20000004%'), '|',
                 (SELECT CASE WHEN COUNT(*) > 0 THEN 'SI' ELSE 'NO' END FROM mail.ENVIO WHERE PLANTILLA = 'HALLAZGO_486'));
SET @rs = CASE WHEN LEFT(@rs, 1) <> '0' THEN STUFF(@rs, 1, CHARINDEX('|', @rs) - 1, 'SI') ELSE @rs END;
EXEC pru.sp_igual N'PAGOS: repetidos en el archivo avisan (enmascarado) y se arriban todos', N'SI|SI', @rs;

/* Reglas nuevas en la semilla y PRIME+4DIG ya no es llave */
SET @rs = CONCAT((SELECT COUNT(*) FROM cfg.VALIDACION_DATO WHERE CLIENTE = '486' AND TIPO = 'DIGITOS'), '|',
                 (SELECT COUNT(*) FROM cfg.VALIDACION_DATO WHERE CLIENTE = '486' AND TIPO = 'ARCHIVO_IGUAL'), '|',
                 (SELECT COUNT(*) FROM cfg.VALIDACION_DATO WHERE CLIENTE = '486' AND TIPO = 'CRUCE_DAT'), '|',
                 (SELECT COUNT(*) FROM cfg.VALIDACION_DATO WHERE CLIENTE = '486' AND CODIGO LIKE 'SALDOS%' AND TIPO = 'LLAVE_UNICA'), '|',
                 (SELECT CAST(ACTIVO AS INT) FROM cfg.VALIDACION_DATO WHERE CLIENTE = '486' AND CODIGO = 'MAESTRA_TDC' AND CAMPO = 'PRIME4DIG' AND TIPO = 'LLAVE_UNICA'), '|',
                 (SELECT STRING_AGG(CONCAT(CODIGO, '=', LLAVE_DAT), ',') WITHIN GROUP (ORDER BY CODIGO) FROM cfg.ARCHIVO WHERE CLIENTE = '486' AND CODIGO LIKE 'MAESTRA%'));
EXEC pru.sp_igual N'VALIDACION: reglas nuevas (dígitos, archivo igual, cruce, repetidos en saldos), PRIME+4DIG apagado, devolución por RIESGO',
     N'2|5|2|2||MAESTRA_CONSUMO=RIESGO,MAESTRA_HIPO=RIESGO,MAESTRA_TDC=RIESGO', @rs;

/* Prueba de lectura: lee y valida sin tocar el DAT ni la base guardada */
SELECT @dat = COUNT(*) FROM dat.DAT_486;
SELECT @bra = COUNT(*) FROM dat.BASE_RECIBIDA_ARCHIVO;
EXEC ops.sp_prueba_lectura @proceso = 'ASIG', @fecha = '2031-01-06';
SET @c = (SELECT MAX(ID_CORRIDA) FROM ops.CORRIDA WHERE PROCESO = 'PRUEBA');
SET @rs = CONCAT((SELECT STRING_AGG(CONCAT(CODIGO, ':', ESTATUS), ',') WITHIN GROUP (ORDER BY CODIGO) FROM ops.ARCHIVO_CARGADO WHERE ID_CORRIDA = @c AND ESTATUS = 'CARGADO'), '|',
                 (SELECT COUNT(*) FROM dat.DAT_486) - @dat, '|', (SELECT COUNT(*) FROM dat.BASE_RECIBIDA_ARCHIVO) - @bra, '|',
                 (SELECT CONCAT(PROCESO, ':', ESTATUS) FROM ops.CORRIDA WHERE ID_CORRIDA = @c));
EXEC pru.sp_igual N'PRUEBA LECTURA: lee y valida las bases sin tocar el DAT ni la base guardada; corrida PRUEBA cancelada',
     N'MAESTRA_CONSUMO:CARGADO,MAESTRA_TDC:CARGADO|0|0|PRUEBA:CANCELADA', @rs;

/* ARCHIVO_IGUAL y CRUCE_DAT con los saldos: la huella de la prueba de lectura se pasa a una actualización OK anterior */
UPDATE cfg.VALIDACION_DATO SET ACTIVO = 1 WHERE CLIENTE = '486' AND TIPO = 'ARCHIVO_IGUAL';
UPDATE cfg.VALIDACION_DATO SET PCT_MAX = 0 WHERE CLIENTE = '486' AND TIPO = 'CRUCE_DAT' AND CODIGO = 'SALDOS_TDC';
EXEC ops.sp_prueba_lectura @proceso = 'ACT', @fecha = '2031-01-06';
SET @c = (SELECT MAX(ID_CORRIDA) FROM ops.CORRIDA WHERE PROCESO = 'PRUEBA');
DECLARE @act_ok INT = (SELECT MIN(ID_CORRIDA) FROM ops.CORRIDA WHERE PROCESO = 'ACT' AND ESTATUS = 'OK');
DELETE FROM ops.ARCHIVO_HUELLA WHERE ID_CORRIDA = @act_ok;
UPDATE ops.ARCHIVO_HUELLA SET ID_CORRIDA = @act_ok WHERE ID_CORRIDA = @c;
EXEC ops.sp_prueba_lectura @proceso = 'ACT', @fecha = '2031-01-07';
SET @c = (SELECT MAX(ID_CORRIDA) FROM ops.CORRIDA WHERE PROCESO = 'PRUEBA');
SET @rs = CONCAT((SELECT COUNT(*) FROM ops.VALIDACION_ENTRADA WHERE ID_CORRIDA = @c AND CODIGO = 'SALDOS_TDC' AND TIPO = 'ARCHIVO_IGUAL' AND DETIENE = 1), '|',
                 (SELECT COUNT(*) FROM ops.VALIDACION_ENTRADA WHERE ID_CORRIDA = @c AND CODIGO = 'SALDOS_TDC' AND TIPO = 'CRUCE_DAT' AND DETIENE = 1 AND ANOMALOS > 0), '|',
                 (SELECT COUNT(*) FROM ops.VALIDACION_ENTRADA WHERE ID_CORRIDA = @c AND TIPO = 'LLAVE_UNICA'));
UPDATE cfg.VALIDACION_DATO SET ACTIVO = 0 WHERE CLIENTE = '486' AND TIPO = 'ARCHIVO_IGUAL';
UPDATE cfg.VALIDACION_DATO SET PCT_MAX = 100 WHERE CLIENTE = '486' AND TIPO = 'CRUCE_DAT';
EXEC pru.sp_igual N'VALIDACION: archivo idéntico al de un día anterior y saldos que no cruzan con el DAT detienen; sin repetidos no hay aviso',
     N'1|1|0', @rs;

/* Riesgo repetido entre segmentos: detiene la asignación y avisa */
DECLARE @dup INT, @tdc_id INT = (SELECT ID_ARCHIVO FROM cfg.ARCHIVO WHERE CLIENTE = '486' AND CODIGO = 'MAESTRA_TDC'),
        @con_id INT = (SELECT ID_ARCHIVO FROM cfg.ARCHIVO WHERE CLIENTE = '486' AND CODIGO = 'MAESTRA_CONSUMO');
EXEC ops.sp_corrida_iniciar '486', 'ASIG', '2031-01-08', NULL, @dup OUTPUT;
INSERT INTO ops.ARCHIVO_CARGADO (ID_CORRIDA, ID_ARCHIVO, CODIGO, RUTA, ESTATUS) VALUES (@dup, @tdc_id, 'MAESTRA_TDC', N'prueba', 'CARGADO'), (@dup, @con_id, 'MAESTRA_CONSUMO', N'prueba', 'CARGADO');
INSERT INTO stg.ENT_MAESTRA_TDC (ID_CORRIDA, FILA, CUENTA, RIESGO, SEGMENTO2) VALUES (@dup, 2, '7000000001', '7000000001', 'TDC'), (@dup, 3, '7000000002', '7000000002', 'TDC');
INSERT INTO stg.ENT_MAESTRA_CONSUMO (ID_CORRIDA, FILA, CUENTA, RIESGO, SEGMENTO2) VALUES (@dup, 2, '7000000001', '7000000001', 'CONSUMO');
SET @err = 0;
BEGIN TRY
    EXEC ops.sp_asig_unir_layout @dup;
END TRY
BEGIN CATCH
    SET @err = ERROR_NUMBER();
END CATCH;
SET @rs = CONCAT(@err, '|', (SELECT CONCAT(TIPO, ':', CAMPO, ':', ANOMALOS, ':', CAST(DETIENE AS INT)) FROM ops.VALIDACION_ENTRADA WHERE ID_CORRIDA = @dup AND CODIGO = 'LAYOUT_486'), '|',
                 (SELECT COUNT(*) FROM mail.ENVIO WHERE ID_CORRIDA = @dup AND PLANTILLA = 'VALIDACION_ENTRADA_486'));
EXEC ops.sp_corrida_finalizar @dup, 'CANCELADA', N'Prueba de riesgo repetido entre segmentos';
EXEC pru.sp_igual N'LLAVE: el mismo riesgo en TDC y Consumo detiene la asignación y avisa al equipo', N'50025|LLAVE_UNICA:RIESGO:1:1|1', @rs;

/* Riesgo repetido dentro de una base y riesgo vacío: sin tolerancia, detienen la asignación (no van a rechazos) */
EXEC ops.sp_corrida_iniciar '486', 'ASIG', '2031-01-09', NULL, @dup OUTPUT;
INSERT INTO ops.ARCHIVO_CARGADO (ID_CORRIDA, ID_ARCHIVO, CODIGO, RUTA, ESTATUS) VALUES (@dup, @tdc_id, 'MAESTRA_TDC', N'prueba', 'CARGADO');
INSERT INTO stg.ENT_MAESTRA_TDC (ID_CORRIDA, FILA, CUENTA, RIESGO, SEGMENTO2)
VALUES (@dup, 2, '7000000011', '7000000011', 'TDC'), (@dup, 3, '7000000011', '7000000011', 'TDC'), (@dup, 4, '', '', 'TDC'), (@dup, 5, '7000000012', '7000000012', 'TDC');
SET @err = 0;
BEGIN TRY
    EXEC ops.sp_asig_unir_layout @dup;
END TRY
BEGIN CATCH
    SET @err = ERROR_NUMBER();
END CATCH;
SET @rs = CONCAT(@err, '|', (SELECT STRING_AGG(CONCAT(TIPO, ':', CAMPO, ':', ANOMALOS, ':', CAST(DETIENE AS INT)), ',') WITHIN GROUP (ORDER BY TIPO)
                             FROM ops.VALIDACION_ENTRADA WHERE ID_CORRIDA = @dup AND CODIGO = 'LAYOUT_486'), '|',
                 (SELECT COUNT(*) FROM ops.RECHAZO WHERE ID_CORRIDA = @dup), '|',
                 (SELECT COUNT(*) FROM mail.ENVIO WHERE ID_CORRIDA = @dup AND PLANTILLA = 'VALIDACION_ENTRADA_486'));
EXEC ops.sp_corrida_finalizar @dup, 'CANCELADA', N'Prueba de riesgo repetido dentro de una base y vacío';
EXEC pru.sp_igual N'LLAVE: riesgo repetido dentro de una base y riesgo vacío detienen la asignación, avisan y no van a rechazos',
     N'50025|LLAVE_UNICA:RIESGO:1:1,NO_VACIO:RIESGO:1:1|0|1', @rs;

/* Avisos: mismo riesgo con otro RFC y cambio de segmento (no detienen) */
DECLARE @av INT, @t1 VARCHAR(20) = '7100000001', @c1 VARCHAR(20) = '7100000002';
INSERT INTO dat.DAT_486 (FOLIO, CLIENTE, CUENTA, CUENTA2, RIESGO, SEGMENTO2, RFC, CTA_BANCO)
VALUES ('910001', '486', @t1, '486-910001', @t1, 'TDC', 'XAXX010101000', 'T1'), ('910002', '486', @c1, '486-910002', @c1, 'CONSUMO', 'XAXX010101000', @c1);
EXEC ops.sp_corrida_iniciar '486', 'ASIG', '2031-01-09', NULL, @av OUTPUT;
INSERT INTO ops.ARCHIVO_CARGADO (ID_CORRIDA, ID_ARCHIVO, CODIGO, RUTA, ESTATUS) VALUES (@av, @tdc_id, 'MAESTRA_TDC', N'prueba', 'CARGADO');
INSERT INTO stg.ENT_MAESTRA_TDC (ID_CORRIDA, FILA, CUENTA, RIESGO, RFC, SEGMENTO2)
VALUES (@av, 2, @t1, @t1, 'OTRO010101AAA', 'TDC'), (@av, 3, @c1, @c1, (SELECT RFC FROM dat.DAT_486 WHERE RIESGO = @c1), 'TDC');
EXEC ops.sp_asig_unir_layout @av;
SET @rs = CONCAT((SELECT CONCAT(ESTATUS, ':', REGISTROS) FROM ops.BITACORA WHERE ID_CORRIDA = @av AND PASO = 'ASIG AVISOS LLAVE'), '|',
                 (SELECT CASE WHEN MENSAJE LIKE N'%otro RFC%: 1%' AND MENSAJE LIKE N'%CONSUMO -> TDC%' AND MENSAJE NOT LIKE N'%' + @t1 + N'%' THEN 'SI' ELSE 'NO' END
                  FROM ops.BITACORA WHERE ID_CORRIDA = @av AND PASO = 'ASIG AVISOS LLAVE'), '|',
                 (SELECT COUNT(*) FROM mail.ENVIO WHERE ID_CORRIDA = @av AND PLANTILLA = 'HALLAZGO_486'));
EXEC ops.sp_corrida_finalizar @av, 'CANCELADA', N'Prueba de avisos de la llave';
DELETE FROM dat.DAT_486 WHERE RIESGO IN (@t1, @c1);
EXEC pru.sp_igual N'LLAVE: avisa (enmascarado) el riesgo con otro RFC y el cambio de segmento, sin detener', N'AVISO:2|SI|1', @rs;

/* Bases por archivo: la base que ya cargó una corrida no se vuelve a tomar; una segunda base del mismo segmento sí */
DECLARE @p1 INT, @p2 INT, @seg INT, @ok1 INT;
SET @f = '2031-01-11';
EXEC ops.sp_corrida_iniciar '486', 'ASIG', @f, NULL, @ok1 OUTPUT;
/* Todas las bases de la carpeta de ese día ya cargadas por una asignación OK */
DECLARE @dir_b TABLE (subdirectory NVARCHAR(512), depth INT, [file] INT);
DECLARE @carp_b NVARCHAR(400) = (SELECT cfg.fn_ruta(RUTA, @f) FROM cfg.ARCHIVO WHERE ID_ARCHIVO = @tdc_id);
INSERT INTO @dir_b EXEC master.sys.xp_dirtree @carp_b, 1, 1;
INSERT INTO ops.ARCHIVO_CARGADO (ID_CORRIDA, ID_ARCHIVO, CODIGO, RUTA, ESTATUS)
SELECT @ok1, a.ID_ARCHIVO, a.CODIGO, cfg.fn_ruta(a.RUTA, @f) + d.subdirectory, 'CARGADO'
FROM cfg.ARCHIVO a JOIN @dir_b d ON d.[file] = 1
 AND d.subdirectory LIKE REPLACE(REPLACE(REPLACE(a.PATRON_NOMBRE, N'{AAAAMMDD}', N'%'), N'{DD-MM-AAAA}', N'%'), N'{AAAA-MM-DD}', N'%') COLLATE Latin1_General_CI_AI
WHERE a.ID_ARCHIVO IN (@tdc_id, @con_id) AND cfg.fn_ruta(a.RUTA, @f) = @carp_b
  AND NOT EXISTS (SELECT 1 FROM ops.ARCHIVO_CARGADO x WHERE x.ID_CORRIDA = @ok1 AND x.ID_ARCHIVO = a.ID_ARCHIVO);
EXEC ops.sp_corrida_finalizar @ok1, 'OK', N'Prueba de asignación por segmento (ya asignada)';
EXEC ops.sp_archivos_presentes '486', 'ASIG', @f, @p1 OUTPUT, @solo_pendientes = 1;
EXEC ops.sp_archivos_presentes '486', 'ASIG', '2031-01-10', @p2 OUTPUT, @solo_pendientes = 1;
EXEC ops.sp_corrida_iniciar '486', 'ASIG', @f, NULL, @seg OUTPUT;
SET @msg = NULL;
BEGIN TRY
    EXEC ops.sp_cargar_proceso @seg, @n OUTPUT;
END TRY
BEGIN CATCH
    SET @msg = CONCAT(ERROR_NUMBER(), ':', LEFT(ERROR_MESSAGE(), 27));
END CATCH;
EXEC ops.sp_corrida_finalizar @seg, 'CANCELADA', N'Prueba de asignación por segmento';
SET @rs = CONCAT(CASE WHEN @f IS NULL THEN 'SIN FECHA' ELSE '' END, @p1, '|', @p2, '|', @msg, '|',
                 (SELECT COUNT(*) FROM ops.BITACORA WHERE ID_CORRIDA = @seg AND PASO = 'CARGA SEGMENTOS' AND ESTATUS = 'AVISO'));
EXEC pru.sp_igual N'BASES: la base que ya cargó una corrida no se vuelve a tomar (el mismo archivo, aunque sea otro día)',
     N'0|0|50024:No llegó ninguna base nueva|1', @rs;

/* Modo de prueba: correos redirigidos y CYBER solo lectura; al apagar todo regresa */
EXEC ops.sp_prueba_modo @activar = 1, @correo = N'prueba@ejemplo.com', @carpeta = N'/tmp/prueba/';
CREATE TABLE #armado (PARA NVARCHAR(MAX), CC NVARCHAR(MAX), CCO NVARCHAR(MAX), ASUNTO NVARCHAR(255), CUERPO_HTML NVARCHAR(MAX), ADJUNTOS NVARCHAR(MAX));
INSERT INTO #armado EXEC mail.sp_enviar @plantilla = 'HALLAZGO_486', @solo_prueba = 1;
DECLARE @tc INT = (SELECT TOP (1) ID_CORRIDA FROM ops.CYBER_SCRIPT WHERE SCRIPT = 'TEL_ACTIVA_BANDERA' ORDER BY ID_CORRIDA DESC);
SET @err = 0;
BEGIN TRY
    EXEC ops.sp_cyber_ejecutar @tc, 'TEL_ACTIVA_BANDERA';      -- sin servidor vinculado: en modo prueba no falla, no ejecuta
END TRY
BEGIN CATCH
    SET @err = ERROR_NUMBER();
END CATCH;
SET @rs = CONCAT((SELECT VALOR FROM cfg.PARAMETRO WHERE CLIENTE = '486' AND CLAVE = 'CYBER_SOLO_LECTURA'), '|',
                 (SELECT CONCAT(PARA, ':', CASE WHEN CC IS NULL AND CCO IS NULL THEN 'SOLO' ELSE 'CON COPIA' END, ':', LEFT(ASUNTO, 8)) FROM #armado), '|',
                 @err, '|', (SELECT TOP (1) ESTATUS FROM ops.BITACORA WHERE ID_CORRIDA = @tc AND PASO = 'CYBER EJECUTA' ORDER BY ID DESC), '|',
                 (SELECT VALOR FROM cfg.PARAMETRO WHERE CLIENTE = '486' AND CLAVE = 'RUTA_SALIDA'));
DECLARE @mis_antes NVARCHAR(400) = (SELECT VALOR FROM ops.PRUEBA_PARAM WHERE CLIENTE = '486' AND CLAVE = 'RUTA_SALIDA');
EXEC ops.sp_prueba_modo @activar = 0;
SET @rs = CONCAT(@rs, '|', (SELECT STRING_AGG(CONCAT(CLAVE, '=', VALOR), ',') WITHIN GROUP (ORDER BY CLAVE) FROM cfg.PARAMETRO WHERE CLIENTE = '486' AND CLAVE IN ('CORREO_PRUEBA_PARA', 'CYBER_SOLO_LECTURA')), '|',
                 CASE WHEN (SELECT VALOR FROM cfg.PARAMETRO WHERE CLIENTE = '486' AND CLAVE = 'RUTA_SALIDA') = @mis_antes THEN 'SALIDA REPUESTA' ELSE 'SALIDA NO' END, '|',
                 (SELECT COUNT(*) FROM ops.PRUEBA_PARAM));
EXEC pru.sp_igual N'PRUEBA ENTORNO: modo prueba manda correos solo a la dirección de prueba, no escribe en CYBER y al apagarse repone todo',
     N'1|prueba@ejemplo.com:SOLO:[PRUEBA]|0|AVISO|/tmp/prueba/|CORREO_PRUEBA_PARA=,CYBER_SOLO_LECTURA=0|SALIDA REPUESTA|0', @rs;

/* Cambio de llave de lo ya cargado (FoxPro): la llave del DAT es RIESGO y CUENTA se queda con la cuenta creada
   (en TDC la armada), que también pasa a CTA_BANCO; el histórico TDC pasa al riesgo; las corridas de antes ya no se revierten.
   Una cuenta cuya única llave es la armada (sin riesgo propio) la conserva. */
INSERT INTO dat.DAT_486 (FOLIO, CLIENTE, CUENTA, CUENTA2, RIESGO, SEGMENTO2, SUB_CTE)
VALUES ('900001', '486', '9001XAXX010101000', '486-900001', '1000009001', 'TDC', 'NVA'),
       ('900002', '486', '9002XAXX010101000', '486-900002', '9002XAXX010101000', 'TDC', 'NVA');
INSERT INTO dat.HISTORIA_FOLIO (CLIENTE, CUENTA, FOLIO, CUENTA2, SEGMENTO2, RIESGO, SUB_CTE, ESTATUS, FE_ALTA, ID_CORRIDA_ALTA)
VALUES ('486', '9001XAXX010101000', 900001, '486-900001', 'TDC', '1000009001', 'NVA', 'A', '2026-01-01', 0);
DECLARE @ult INT = (SELECT MAX(ID_CORRIDA) FROM ops.CORRIDA);
EXEC ops.sp_llave_riesgo_migrar @confirmar = 1, @mostrar = 0;
SET @err = 0;
BEGIN TRY
    EXEC ops.sp_revertir_corrida @ult, @confirmar = 0;
END TRY
BEGIN CATCH
    SET @err = ERROR_NUMBER();
END CATCH;
SET @rs = CONCAT((SELECT CONCAT(RIESGO, ':', CUENTA, ':', CTA_BANCO) FROM dat.DAT_486 WHERE CUENTA2 = '486-900001'), '|',
                 (SELECT CONCAT(RIESGO, ':', CUENTA, ':', CTA_BANCO) FROM dat.DAT_486 WHERE CUENTA2 = '486-900002'), '|',
                 (SELECT CONCAT(CUENTA, ':', CTA_BANCO) FROM dat.HISTORIA_FOLIO WHERE CUENTA2 = '486-900001'), '|',
                 (SELECT COUNT(*) FROM dat.DAT_486 WHERE CTA_BANCO IS NULL), '|',
                 CASE WHEN (SELECT TRY_CONVERT(INT, VALOR) FROM cfg.PARAMETRO WHERE CLIENTE = '486' AND CLAVE = 'LLAVE_RIESGO_MIGRADA') = @ult THEN 'MARCA' ELSE 'SIN MARCA' END, '|',
                 CASE WHEN @err IN (50303, 50304, 50305) THEN 'NO REVIERTE' ELSE CONCAT('REVIERTE ', @err) END);
DELETE FROM dat.HISTORIA_FOLIO WHERE CUENTA2 IN ('486-900001', '486-900002');
DELETE FROM dat.DAT_486 WHERE CUENTA2 IN ('486-900001', '486-900002');
DELETE FROM cfg.PARAMETRO WHERE CLIENTE = '486' AND CLAVE = 'LLAVE_RIESGO_MIGRADA';
EXEC pru.sp_igual N'LLAVE: ops.sp_llave_riesgo_migrar deja la llave en RIESGO y la cuenta creada en CUENTA y CTA_BANCO (histórico TDC al riesgo) y marca hasta dónde no se revierte',
     N'1000009001:9001XAXX010101000:9001XAXX010101000|9002XAXX010101000:9002XAXX010101000:9002XAXX010101000|1000009001:9001XAXX010101000|0|MARCA|NO REVIERTE', @rs;
GO

/* ---------------------------------------------------------------------
   Blanqueo de ETIQUETA6 (correo 'RE: Etiquetado REE', 23/11): por tramo (SEG del archivo de saldos)
   --------------------------------------------------------------------- */
DECLARE @cb INT, @rs NVARCHAR(4000);
INSERT INTO ops.CORRIDA (CLIENTE, PROCESO, FECHA_PROCESO) VALUES ('486', 'ACT', '2026-11-26');
SET @cb = SCOPE_IDENTITY();
INSERT INTO dat.DAT_486 (FOLIO, CLIENTE, CUENTA, CUENTA2, RIESGO, SEGMENTO2, SUB_CTE, SEG, ETIQUETA6)
VALUES ('910001', '486', 'B6TDCVEN4', '486-910001', 'B6TDCVEN4', 'TDC', 'NVA', 'VEN4', 'REE'),
       ('910002', '486', 'B6TDCVEN2', '486-910002', 'B6TDCVEN2', 'TDC', 'NVA', 'VEN2', 'REE'),
       ('910003', '486', 'B6CONCAST', '486-910003', 'B6CONCAST', 'CONSUMO', 'NVA', 'CASTIGADA', 'REE'),
       ('910004', '486', 'B6CON6089', '486-910004', 'B6CON6089', 'CONSUMO', 'NVA', '60-89', 'REE'),
       ('910005', '486', 'B6TDCSINT', '486-910005', 'B6TDCSINT', 'TDC', 'NVA', NULL, 'REE'),
       ('910006', '486', 'B6TDCNUEV', '486-910006', 'B6TDCNUEV', 'TDC', 'NVA', 'VEN9', 'REE'),
       ('910007', '486', 'B6HIPVEN4', '486-910007', 'B6HIPVEN4', 'HIPOTECARIO', 'NVA', 'VEN4', 'REE');
EXEC ops.sp_etiqueta6_blanqueo @cb;
EXEC ops.sp_act_script_pvs_ree @cb;
SET @rs = CONCAT((SELECT STRING_AGG(CONCAT(RIGHT(CUENTA2, 1), '=', ISNULL(NULLIF(ETIQUETA6, ''), '-')), ',') WITHIN GROUP (ORDER BY CUENTA2)
                  FROM dat.DAT_486 WHERE CUENTA2 LIKE '486-91000_'), '|',
                 (SELECT COUNT(*) FROM ops.ETIQUETA6_BLANQUEO WHERE ID_CORRIDA = @cb AND TIPO = 'TRAMO'), '|',
                 (SELECT COUNT(*) FROM ops.CYBER_SCRIPT WHERE ID_CORRIDA = @cb AND SCRIPT = 'ACT_PVS_REE' AND SENTENCIA LIKE N'%u1ext2=''''%'), '|',
                 (SELECT COUNT(*) FROM ops.BITACORA WHERE ID_CORRIDA = @cb AND PASO = 'ETIQUETA6 BLANQUEO' AND ESTATUS = 'AVISO' AND MENSAJE LIKE N'%TDC VEN9 (1)%'), '|',
                 (SELECT TOP (1) SENTENCIA FROM ops.CYBER_SCRIPT WHERE ID_CORRIDA = @cb AND SCRIPT = 'ACT_PVS_REE' ORDER BY NUM DESC));
/* Apagado: no toca nada */
UPDATE dat.DAT_486 SET ETIQUETA6 = 'REE' WHERE CUENTA2 = '486-910001';
UPDATE cfg.PARAMETRO SET VALOR = '0' WHERE CLIENTE = '486' AND CLAVE = 'ETIQUETA6_BLANQUEO';
EXEC ops.sp_etiqueta6_blanqueo @cb;
SET @rs = CONCAT(@rs, '|', (SELECT ETIQUETA6 FROM dat.DAT_486 WHERE CUENTA2 = '486-910001'));
UPDATE cfg.PARAMETRO SET VALOR = '1' WHERE CLIENTE = '486' AND CLAVE = 'ETIQUETA6_BLANQUEO';
DELETE FROM ops.CYBER_SCRIPT WHERE ID_CORRIDA = @cb;
DELETE FROM ops.ETIQUETA6_BLANQUEO WHERE ID_CORRIDA = @cb;
DELETE FROM dat.DAT_486 WHERE CUENTA2 LIKE '486-91000_';
UPDATE ops.CORRIDA SET ESTATUS = 'CANCELADA', FIN = SYSDATETIME() WHERE ID_CORRIDA = @cb;
EXEC pru.sp_igual N'ETIQUETA6: blanqueo por tramo (TDC solo VEN2/VEN3, Consumo 1-29 a 90+; sin tramo o sin catálogo no se toca; tramo nuevo blanquea con aviso; u1ext2 en ACT_PVS_REE; apagado no toca)',
     N'1=-,2=REE,3=-,4=REE,5=REE,6=-,7=REE|3|3|1|exit;|REE', @rs;
GO

/* ---------------------------------------------------------------------
   ETIQUETA6 inicial desde CYBER (U1EXT2) al migrar (26/11) y corridas del modo de prueba anotadas al empezar
   --------------------------------------------------------------------- */
DECLARE @rs NVARCHAR(4000), @res NVARCHAR(2000);
INSERT INTO dat.DAT_486 (FOLIO, CLIENTE, CUENTA, CUENTA2, RIESGO, SEGMENTO2, SUB_CTE, ETIQUETA6)
VALUES ('920001', '486', 'C6TDCREE', '486-920001', 'C6TDCREE', 'TDC', 'NVA', NULL),
       ('920002', '486', 'C6CONREE', '486-920002', 'C6CONREE', 'CONSUMO', 'NVA', ''),
       ('920003', '486', 'C6YATIENE', '486-920003', 'C6YATIENE', 'TDC', 'NVA', 'REE'),
       ('920004', '486', 'C6OTRO', '486-920004', 'C6OTRO', 'TDC', 'NVA', NULL),
       ('920005', '486', 'C6SINCYB', '486-920005', 'C6SINCYB', 'TDC', 'NVA', NULL);
DROP TABLE IF EXISTS pru.UDA1;
CREATE TABLE pru.UDA1 (U1ACCT VARCHAR(28), U1EXT2 VARCHAR(5));
INSERT INTO pru.UDA1 VALUES ('486-920001', 'REE  '), ('486-920002', 'ree'), ('486-920003', 'REE'), ('486-920004', 'TOP1'), ('486-999999', 'REE'), ('486-920005', ' ');
EXEC ops.sp_etiqueta6_desde_cyber @mostrar = 0, @resumen = @res OUTPUT, @desde_tabla = N'pru.UDA1';
SET @rs = CONCAT((SELECT COUNT(*) FROM dat.DAT_486 WHERE CUENTA2 LIKE '486-92000_' AND ETIQUETA6 = 'REE'), '|');
EXEC ops.sp_etiqueta6_desde_cyber @confirmar = 1, @mostrar = 0, @resumen = @res OUTPUT, @desde_tabla = N'pru.UDA1';
SET @rs = CONCAT(@rs, (SELECT STRING_AGG(CONCAT(RIGHT(CUENTA2, 1), '=', ISNULL(NULLIF(ETIQUETA6, ''), '-')), ',') WITHIN GROUP (ORDER BY CUENTA2)
                       FROM dat.DAT_486 WHERE CUENTA2 LIKE '486-92000_'), '|', @res);
SET @res = NULL;
BEGIN TRY EXEC ops.sp_etiqueta6_desde_cyber @mostrar = 0; END TRY BEGIN CATCH SET @res = CAST(ERROR_NUMBER() AS NVARCHAR(10)); END CATCH;
SET @rs = CONCAT(@rs, '|', @res);
DELETE FROM dat.DAT_486 WHERE CUENTA2 LIKE '486-92000_';
DROP TABLE pru.UDA1;
EXEC pru.sp_igual N'ETIQUETA6 DESDE CYBER: toma REE de U1EXT2 en las cuentas sin etiqueta (sin espacios ni mayúsculas), no pisa la que ya tiene, no toma valores fuera del catálogo; sin servidor vinculado 50410',
     N'1|1=REE,2=REE,3=REE,4=-,5=-|Aplicado: 2 cuentas toman su etiqueta de CYBER (U1EXT2); ya tenían ETIQUETA6: 1; valor no reconocido: 1; no están en el DAT: 1.|50410', @rs;

/* Modo de prueba: la corrida que arranca con el modo encendido queda en ops.PRUEBA_CORRIDA desde el inicio (el paso 7 la revierte aunque se corte) */
DECLARE @cp INT, @cn INT;
EXEC ops.sp_prueba_modo @activar = 1, @correo = N'prueba@ejemplo.com', @carpeta = N'/tmp/prueba/';
EXEC ops.sp_corrida_iniciar '486', 'ACT', '2026-11-27', NULL, @cp OUTPUT;
UPDATE ops.CORRIDA SET ESTATUS = 'CANCELADA', FIN = SYSDATETIME() WHERE ID_CORRIDA = @cp;
SET @rs = CONCAT((SELECT PROCESO FROM ops.PRUEBA_CORRIDA WHERE ID_CORRIDA = @cp), '|');
DELETE FROM ops.PRUEBA_CORRIDA WHERE ID_CORRIDA = @cp;
EXEC ops.sp_prueba_modo @activar = 0;
EXEC ops.sp_corrida_iniciar '486', 'ACT', '2026-11-27', NULL, @cn OUTPUT;
UPDATE ops.CORRIDA SET ESTATUS = 'CANCELADA', FIN = SYSDATETIME() WHERE ID_CORRIDA = @cn;
SET @rs = CONCAT(@rs, (SELECT COUNT(*) FROM ops.PRUEBA_CORRIDA WHERE ID_CORRIDA = @cn));
SET @res = NULL;
BEGIN TRY EXEC ops.sp_prueba_revertir @confirmar = 0, @anotar_corrida = -1; END TRY BEGIN CATCH SET @res = CAST(ERROR_NUMBER() AS NVARCHAR(10)); END CATCH;
SET @rs = CONCAT(@rs, '|', @res);
EXEC pru.sp_igual N'PRUEBA ENTORNO: con el modo de prueba encendido la corrida queda anotada al iniciar; con el modo apagado no; @anotar_corrida inválida 50856', N'ACT|0|50856', @rs;
GO

/* ---------------------------------------------------------------------
   Saldos de temporada (descuentos navideños, sql/24). Al final del archivo: crea corridas.
   --------------------------------------------------------------------- */
DECLARE @tp INT, @rs NVARCHAR(4000), @tc INT, @ta INT, @t1 NVARCHAR(400);
DECLARE @tsal TABLE (CUENTA VARCHAR(30), S1 DECIMAL(18,2), S2 DECIMAL(18,2), S3 DECIMAL(18,2), ULT INT);
UPDATE cfg.PARAMETRO SET VALOR = '1' WHERE CLIENTE = '486' AND CLAVE = 'SALDOS_TEMPORADA';

/* Diciembre: SALDO1 = DICIEMBRE, SALDO2 = ENERO, SALDO3 = 0; la columna de plazos no hace falta */
EXEC ops.sp_prueba_lectura @proceso = 'ASIG', @fecha = '2026-12-10';
SET @tp = (SELECT MAX(ID_CORRIDA) FROM ops.CORRIDA WHERE PROCESO = 'PRUEBA');
EXEC ops.sp_temporada_ceros @tp;
SET @rs = CONCAT((SELECT CONCAT(SALDO1, ':', SALDO2, ':', SALDO3) FROM stg.ENT_MAESTRA_TDC WHERE ID_CORRIDA = @tp AND RIESGO = '1000000001'), '|',
                 (SELECT CONCAT(SALDO1, ':', SALDO2, ':', SALDO3) FROM stg.ENT_MAESTRA_CONSUMO WHERE ID_CORRIDA = @tp AND CUENTA = '20000001'), '|',
                 (SELECT STRING_AGG(CONCAT(CODIGO, ':', MES, ':', MES_SIGUIENTE), ',') WITHIN GROUP (ORDER BY CODIGO) FROM ops.TEMPORADA_SALDOS WHERE ID_CORRIDA = @tp), '|',
                 (SELECT COUNT(*) FROM ops.VALIDACION_ENTRADA WHERE ID_CORRIDA = @tp AND DETIENE = 1));
EXEC pru.sp_igual N'TEMPORADA: diciembre toma SALDO1 = DICIEMBRE, SALDO2 = ENERO y SALDO3 = 0 (sin columna de plazos)',
     N'2500.00:2600.00:0.00|800.00:810.00:0.00|MAESTRA_CONSUMO:DICIEMBRE:ENERO,MAESTRA_TDC:DICIEMBRE:ENERO|0', @rs;

/* Noviembre (primer mes): SALDO1 = columna habitual, SALDO2 = DICIEMBRE */
EXEC ops.sp_prueba_lectura @proceso = 'ASIG', @fecha = '2026-11-20';
SET @tp = (SELECT MAX(ID_CORRIDA) FROM ops.CORRIDA WHERE PROCESO = 'PRUEBA');
EXEC ops.sp_temporada_ceros @tp;
SET @rs = CONCAT((SELECT CONCAT(SALDO1, ':', SALDO2, ':', SALDO3) FROM stg.ENT_MAESTRA_TDC WHERE ID_CORRIDA = @tp AND RIESGO = '1000000001'), '|',
                 (SELECT CONCAT(SALDO1, ':', SALDO2, ':', SALDO3) FROM stg.ENT_MAESTRA_CONSUMO WHERE ID_CORRIDA = @tp AND CUENTA = '20000001'));
EXEC pru.sp_igual N'TEMPORADA: noviembre toma SALDO1 de la columna habitual y SALDO2 = DICIEMBRE', N'3000.00:2500.00:0.00|900.00:800.00:0.00', @rs;

/* Febrero (último mes): SALDO1 = FEBRERO, SALDO2 y SALDO3 en 0; vacío = 0 */
EXEC ops.sp_prueba_lectura @proceso = 'ASIG', @fecha = '2027-02-10';
SET @tp = (SELECT MAX(ID_CORRIDA) FROM ops.CORRIDA WHERE PROCESO = 'PRUEBA');
EXEC ops.sp_temporada_ceros @tp;
SET @rs = CONCAT((SELECT CONCAT(SALDO1, ':', SALDO2, ':', SALDO3) FROM stg.ENT_MAESTRA_TDC WHERE ID_CORRIDA = @tp AND RIESGO = '1000000001'), '|',
                 (SELECT CONCAT(SALDO1, ':', SALDO2, ':', SALDO3) FROM stg.ENT_MAESTRA_CONSUMO WHERE ID_CORRIDA = @tp AND CUENTA = '20000001'), '|',
                 (SELECT COUNT(*) FROM ops.VALIDACION_ENTRADA WHERE ID_CORRIDA = @tp AND TIPO = 'TEMPORADA'));
EXEC pru.sp_igual N'TEMPORADA: febrero toma SALDO1 = FEBRERO, SALDO2 y SALDO3 en 0; descuento vacío = 0', N'2700.00:0.00:0.00|0.00:0.00:0.00|0', @rs;

/* Encendida fuera de los meses (marzo): columnas habituales y aviso para apagarla */
EXEC ops.sp_prueba_lectura @proceso = 'ASIG', @fecha = '2027-03-10';
SET @tp = (SELECT MAX(ID_CORRIDA) FROM ops.CORRIDA WHERE PROCESO = 'PRUEBA');
SET @rs = CONCAT((SELECT CONCAT(SALDO1, ':', SALDO2) FROM stg.ENT_MAESTRA_TDC WHERE ID_CORRIDA = @tp AND RIESGO = '1000000001'), '|',
                 (SELECT COUNT(*) FROM ops.VALIDACION_ENTRADA WHERE ID_CORRIDA = @tp AND TIPO = 'TEMPORADA' AND DETIENE = 0), '|',
                 (SELECT COUNT(*) FROM ops.TEMPORADA_SALDOS WHERE ID_CORRIDA = @tp));
EXEC pru.sp_igual N'TEMPORADA: encendida en marzo usa las columnas habituales y avisa que hay que apagarla', N'3000.00:4500.00|2|0', @rs;

/* Apagada con columnas de temporada en la base: columnas habituales y aviso para encenderla */
UPDATE cfg.PARAMETRO SET VALOR = '0' WHERE CLIENTE = '486' AND CLAVE = 'SALDOS_TEMPORADA';
EXEC ops.sp_prueba_lectura @proceso = 'ASIG', @fecha = '2026-12-10';
SET @tp = (SELECT MAX(ID_CORRIDA) FROM ops.CORRIDA WHERE PROCESO = 'PRUEBA');
SET @rs = CONCAT((SELECT CONCAT(SALDO1, ':', SALDO2) FROM stg.ENT_MAESTRA_TDC WHERE ID_CORRIDA = @tp AND RIESGO = '1000000001'), '|',
                 (SELECT COUNT(*) FROM ops.VALIDACION_ENTRADA WHERE ID_CORRIDA = @tp AND TIPO = 'TEMPORADA' AND DETIENE = 0
                  AND EJEMPLOS LIKE N'%SALDOS[_]TEMPORADA = 0%'));
EXEC pru.sp_igual N'TEMPORADA: apagada con columnas de temporada en la base usa las habituales y avisa', N'3000.00:4500.00|2', @rs;

/* Hora de cambio: el último día del mes por la tarde ya cuenta como el mes siguiente */
UPDATE cfg.PARAMETRO SET VALOR = '1' WHERE CLIENTE = '486' AND CLAVE = 'SALDOS_TEMPORADA';
UPDATE cfg.PARAMETRO SET VALOR = '15:00' WHERE CLIENTE = '486' AND CLAVE = 'SALDOS_TEMPORADA_HORA_CAMBIO';
DECLARE @te1 NVARCHAR(12), @te2 NVARCHAR(12);
INSERT INTO ops.CORRIDA (CLIENTE, PROCESO, FECHA_PROCESO, INICIO, ESTATUS) VALUES ('486', 'PRUEBA', '2026-11-30', '2026-11-30T16:10:00', 'CANCELADA');
SET @tc = SCOPE_IDENTITY();
EXEC ops.sp_temporada_estado @tc, NULL, NULL, @te1 OUTPUT;
UPDATE ops.CORRIDA SET INICIO = '2026-11-30T10:00:00' WHERE ID_CORRIDA = @tc;
EXEC ops.sp_temporada_estado @tc, NULL, NULL, @te2 OUTPUT;
DELETE FROM ops.CORRIDA WHERE ID_CORRIDA = @tc;
UPDATE cfg.PARAMETRO SET VALOR = '' WHERE CLIENTE = '486' AND CLAVE = 'SALDOS_TEMPORADA_HORA_CAMBIO';
SET @rs = CONCAT(@te1, '|', @te2);
EXEC pru.sp_igual N'TEMPORADA: con SALDOS_TEMPORADA_HORA_CAMBIO el 30 de noviembre por la tarde ya es diciembre', N'DICIEMBRE|NOVIEMBRE', @rs;

/* Actualización: al cambiar de mes, SALDO1-3 se recalculan con el último renglón de la base maestra y suben a CYBER.
   Una cuenta TDC y una de Consumo del DAT con su renglón de la base maestra (encabezados como los manda el banco) */
DECLARE @tdc VARCHAR(30) = (SELECT TOP (1) RIESGO FROM dat.DAT_486 WHERE CLIENTE = '486' AND SEGMENTO2 = 'TDC' AND CUENTA2 IS NOT NULL ORDER BY RIESGO),
        @con VARCHAR(30) = (SELECT TOP (1) RIESGO FROM dat.DAT_486 WHERE CLIENTE = '486' AND SEGMENTO2 = 'CONSUMO' AND CUENTA2 IS NOT NULL ORDER BY RIESGO);
DECLARE @bmc TABLE (CODIGO VARCHAR(50), LLAVE NVARCHAR(60), ID_CORRIDA INT, DATOS NVARCHAR(MAX));
INSERT INTO @bmc SELECT CODIGO, LLAVE, ID_CORRIDA, DATOS FROM dat.BASE_MAESTRA_CUENTA
WHERE CLIENTE = '486' AND ((CODIGO = 'MAESTRA_TDC' AND LLAVE = (SELECT LTRIM(RTRIM(RIESGO)) FROM dat.DAT_486 WHERE RIESGO = @tdc))
                        OR (CODIGO = 'MAESTRA_CONSUMO' AND LLAVE = (SELECT LTRIM(RTRIM(RIESGO)) FROM dat.DAT_486 WHERE RIESGO = @con)));
DELETE m FROM dat.BASE_MAESTRA_CUENTA m JOIN @bmc b ON b.CODIGO = m.CODIGO AND b.LLAVE = m.LLAVE WHERE m.CLIENTE = '486';
INSERT INTO dat.BASE_MAESTRA_CUENTA (CLIENTE, CODIGO, LLAVE, ID_CORRIDA, DATOS)
SELECT '486', 'MAESTRA_TDC', LTRIM(RTRIM(RIESGO)), 0,
       N'{"ACC_NUM":"x","MONTO A CUBRIR 1 PAGO LIQUIDACION":"3000.00","MONTO A CUBRIR 1 PAGO LIQUIDACION DICIEMBRE":"2500.00","MONTO A CUBRIR 1 PAGO LIQUIDACION ENERO":"2,600.00","MONTO A CUBRIR 1 PAGO LIQUIDACION FEBRERO":"2700.00"}'
FROM dat.DAT_486 WHERE RIESGO = @tdc
UNION ALL
SELECT '486', 'MAESTRA_CONSUMO', LTRIM(RTRIM(RIESGO)), 0,
       N'{"CREDITO":"x","MONTO A 1 PAGO LIQUIDACION":"900.00","MONTO A 1 PAGO LIQUIDACION DICIEMBRE":"800.00","MONTO A 1 PAGO LIQUIDACION ENERO":"810.00","MONTO A 1 PAGO LIQUIDACION FEBRERO":""}'
FROM dat.DAT_486 WHERE RIESGO = @con;
INSERT INTO @tsal SELECT RIESGO, SALDO1, SALDO2, SALDO3, ID_CORRIDA_ULT FROM dat.DAT_486 WHERE RIESGO IN (@tdc, @con);
INSERT INTO ops.CORRIDA (CLIENTE, PROCESO, FECHA_PROCESO, ESTATUS) VALUES ('486', 'ACT', '2027-01-12', 'CANCELADA');
SET @ta = SCOPE_IDENTITY();
EXEC ops.sp_temporada_act @ta;
EXEC ops.sp_act_script_pvs_ree @ta;
SET @t1 = (SELECT CUENTA2 FROM dat.DAT_486 WHERE RIESGO = @tdc);
SET @rs = CONCAT((SELECT CONCAT(SALDO1, ':', SALDO2, ':', SALDO3) FROM dat.DAT_486 WHERE RIESGO = @tdc), '|',
                 (SELECT CONCAT(SALDO1, ':', SALDO2, ':', SALDO3) FROM dat.DAT_486 WHERE RIESGO = @con), '|',
                 (SELECT COUNT(*) FROM ops.TEMPORADA_CAMBIO WHERE ID_CORRIDA = @ta AND CUENTA IN (@tdc, @con)), '|',
                 (SELECT COUNT(*) FROM ops.CYBER_SCRIPT WHERE ID_CORRIDA = @ta AND SCRIPT = 'ACT_PVS_REE'
                    AND SENTENCIA = CONCAT(N'update RCVRY.uda1 set u1actasig=''000000002600.00'' ,u1vdoasig=''000000002700.00'' ,u1minasig=''000000000000.00'' ,u1uso1=''2600.00'' ,u1uso2=''2700.00'' ,u1uso3=''0.00'' Where u1acct=''', @t1, N''';')));
DELETE FROM ops.CYBER_SCRIPT WHERE ID_CORRIDA = @ta;
DELETE FROM ops.TEMPORADA_CAMBIO WHERE ID_CORRIDA = @ta;
DELETE FROM ops.BITACORA WHERE ID_CORRIDA = @ta;
DELETE FROM ops.CORRIDA WHERE ID_CORRIDA = @ta;
UPDATE d SET SALDO1 = t.S1, SALDO2 = t.S2, SALDO3 = t.S3, ID_CORRIDA_ULT = t.ULT FROM dat.DAT_486 d JOIN @tsal t ON t.CUENTA = d.RIESGO;
UPDATE cfg.PARAMETRO SET VALOR = '0' WHERE CLIENTE = '486' AND CLAVE = 'SALDOS_TEMPORADA';
DELETE FROM dat.BASE_MAESTRA_CUENTA WHERE CLIENTE = '486' AND ID_CORRIDA = 0
  AND ((CODIGO = 'MAESTRA_TDC' AND LLAVE = (SELECT LTRIM(RTRIM(RIESGO)) FROM dat.DAT_486 WHERE RIESGO = @tdc))
    OR (CODIGO = 'MAESTRA_CONSUMO' AND LLAVE = (SELECT LTRIM(RTRIM(RIESGO)) FROM dat.DAT_486 WHERE RIESGO = @con)));
INSERT INTO dat.BASE_MAESTRA_CUENTA (CLIENTE, CODIGO, LLAVE, ID_CORRIDA, DATOS) SELECT '486', CODIGO, LLAVE, ID_CORRIDA, DATOS FROM @bmc;
EXEC pru.sp_igual N'TEMPORADA: la actualización de enero recalcula SALDO1 = ENERO y SALDO2 = FEBRERO con la base guardada (TDC y Consumo) y los sube en ACT_PVS_REE',
     N'2600.00:2700.00:0.00|810.00:0.00:0.00|2|1', @rs;
GO

/* Fecha del nombre de la base (DD-MM-AAAA como manda el banco): ordena por fecha, no por nombre */
DECLARE @fn NVARCHAR(200) = CONCAT(cfg.fn_fecha_nombre(N'BASE MAESTRA_CONSUMO 13-11-2026 - SERTEC.csv'), '|', cfg.fn_fecha_nombre(N'BASE MAESTRA_TARJETA 01-12-2026 - SERTEC.csv'), '|',
            cfg.fn_fecha_nombre(N'base 2026-12-09.csv'), '|', cfg.fn_fecha_nombre(N'base_20261210.csv'), '|', cfg.fn_fecha_nombre(N'BASE MAESTRA_TARJETA.csv'), '|',
            CASE WHEN cfg.fn_fecha_nombre(N'BASE MAESTRA_TARJETA 01-12-2026 - SERTEC.csv') > cfg.fn_fecha_nombre(N'BASE MAESTRA_TARJETA 30-11-2026 - SERTEC.csv') THEN 1 ELSE 0 END);
EXEC pru.sp_igual N'BASES: fecha del nombre de la base (DD-MM-AAAA, AAAA-MM-DD, AAAAMMDD) y orden por fecha', N'2026-11-13|2026-12-01|2026-12-09|2026-12-10||1', @fn;
GO

/* Cómo se ejecutó y quién: MANUAL con el login de la sesión; los pasos del job marcan la sesión como JOB */
DECLARE @c_o INT = (SELECT MAX(ID_CORRIDA) FROM ops.CORRIDA), @o1 NVARCHAR(200), @o2 NVARCHAR(200);
EXEC ops.sp_log @c_o, 'PRUEBA ORIGEN', 'OK', NULL, N'a mano';
SELECT TOP (1) @o1 = CONCAT(ORIGEN, ':', CASE WHEN USUARIO = ORIGINAL_LOGIN() THEN 'USUARIO' ELSE USUARIO END) FROM ops.BITACORA WHERE PASO = 'PRUEBA ORIGEN' ORDER BY ID DESC;
EXEC sp_set_session_context N'BANBAJ_ORIGEN', N'JOB';
EXEC ops.sp_log @c_o, 'PRUEBA ORIGEN', 'OK', NULL, N'job';
EXEC sp_set_session_context N'BANBAJ_ORIGEN', NULL;
SELECT TOP (1) @o2 = ORIGEN FROM ops.BITACORA WHERE PASO = 'PRUEBA ORIGEN' ORDER BY ID DESC;
DELETE FROM ops.BITACORA WHERE PASO = 'PRUEBA ORIGEN';
SET @o1 = CONCAT(@o1, '|', @o2, '|', (SELECT COUNT(*) FROM ops.CORRIDA WHERE ORIGEN = 'MANUAL' AND USUARIO = ORIGINAL_LOGIN()));
DECLARE @o_esp NVARCHAR(200) = CONCAT(N'MANUAL:USUARIO|JOB|', (SELECT COUNT(*) FROM ops.CORRIDA));
EXEC pru.sp_igual N'BITACORA: guarda si fue a mano o por el job y quién lo corrió', @o_esp, @o1;
GO

/* Correos sin enviar: el paso 5 avisa una vez; el reenvío a mano usa el mismo asunto y cuerpo y queda ligado al original */
DECLARE @c_m INT = (SELECT MAX(ID_CORRIDA) FROM ops.CORRIDA), @e1 BIGINT, @nf INT, @nf2 INT, @lf NVARCHAR(2000), @rm NVARCHAR(400);
INSERT INTO mail.ENVIO (ID_CORRIDA, PLANTILLA, PARA, ASUNTO, ESTATUS, ERROR, CUERPO, PERFIL, IMPORTANCIA)
VALUES (@c_m, 'ARCHIVOS_LISTOS_486', N'equipo@ejemplo.com', N'Prueba de reenvío', 'ERROR', N'servidor de correo reiniciado', N'<p>hola</p>', N'perfil_que_no_existe', 'Normal');
SET @e1 = SCOPE_IDENTITY();
EXEC ops.sp_correos_fallidos @marcar = 1, @n = @nf OUTPUT, @lista = @lf OUTPUT;
EXEC ops.sp_correos_fallidos @marcar = 1, @n = @nf2 OUTPUT;                     -- ya avisado: no se repite
EXEC ops.sp_reenviar_correos @id_envio = @e1;                                   -- en CI no hay perfil de correo: el reenvío da error y queda ligado
SET @rm = CONCAT(CASE WHEN @nf >= 1 AND @lf LIKE CONCAT(N'%#', @e1, N' ARCHIVOS_LISTOS_486%') THEN 'AVISA' ELSE CONCAT(@nf, ':', @lf) END, '|', @nf2, '|',
                 (SELECT CONCAT(COUNT(*), ':', MAX(ESTATUS)) FROM mail.ENVIO WHERE REENVIO_DE = @e1), '|',
                 (SELECT COUNT(*) FROM mail.ENVIO WHERE REENVIO_DE = @e1 AND ASUNTO = N'Prueba de reenvío' AND CUERPO = N'<p>hola</p>'), '|',
                 (SELECT COUNT(*) FROM ops.BITACORA WHERE ID_CORRIDA = @c_m AND PASO = 'CORREO REENVIO'));
DELETE FROM mail.ENVIO WHERE ID = @e1 OR REENVIO_DE = @e1;
DELETE FROM ops.BITACORA WHERE ID_CORRIDA = @c_m AND PASO = 'CORREO REENVIO';
EXEC pru.sp_igual N'CORREOS: el paso 5 avisa una vez de los correos sin enviar y ops.sp_reenviar_correos los vuelve a mandar ligados al original',
     N'AVISA|0|1:ERROR|1|1', @rm;
GO

/* Paso de asignación del job con una base atrasada: llegó el 09/12 (fecha en el nombre), se corre el 10/12 después de la
   actualización del 10/12: la corrida queda con fecha 09/12, solo con esa base, sin cambiar a las existentes los campos de
   la actualización, con hallazgo y marcada como JOB */
DECLARE @ruta_con NVARCHAR(400) = (SELECT RUTA FROM cfg.ARCHIVO WHERE CLIENTE = '486' AND CODIGO = 'MAESTRA_CONSUMO'),
        @act10 INT, @ra NVARCHAR(2000), @lat INT, @rl NVARCHAR(1000), @pend NVARCHAR(400);
UPDATE cfg.ARCHIVO SET RUTA = '/datos/asig_atrasada/' WHERE CLIENTE = '486' AND CODIGO = 'MAESTRA_CONSUMO';
/* Sin Ole Automation (Linux) escribir archivos falla y bloquearía el job: aquí no se escriben (el bloqueo se prueba aparte) */
DECLARE @p_ret NVARCHAR(100) = (SELECT VALOR FROM cfg.PARAMETRO WHERE CLIENTE = '486' AND CLAVE = 'RETIRO_AUTOMATICO'),
        @p_exp NVARCHAR(100) = (SELECT VALOR FROM cfg.PARAMETRO WHERE CLIENTE = '486' AND CLAVE = 'EXPORTAR_AUTOMATICO');
UPDATE cfg.PARAMETRO SET VALOR = '0' WHERE CLIENTE = '486' AND CLAVE IN ('RETIRO_AUTOMATICO', 'EXPORTAR_AUTOMATICO');
EXEC ops.sp_corrida_iniciar '486', 'ACT', '2026-12-10', NULL, @act10 OUTPUT;
EXEC ops.sp_corrida_finalizar @act10, 'OK', N'Prueba: actualización del 10/12';
CREATE TABLE #bases (ID_ARCHIVO INT, CODIGO VARCHAR(50), SEGMENTO2 VARCHAR(30), CARPETA NVARCHAR(400), ARCHIVO NVARCHAR(512), FECHA_BASE DATE, FECHA_CARPETA DATE);
EXEC ops.sp_bases_pendientes @fecha = '2026-12-10', @mostrar = 0;
SELECT @pend = STRING_AGG(CONCAT(CODIGO, ':', CONVERT(CHAR(10), FECHA_BASE, 23)), ',') FROM #bases WHERE CODIGO = 'MAESTRA_CONSUMO';
DROP TABLE #bases;
EXEC sp_set_session_context N'BANBAJ_ORIGEN', N'JOB';
EXEC ops.sp_paso_asignacion @fecha = '2026-12-10', @resultado = @ra OUTPUT;
EXEC sp_set_session_context N'BANBAJ_ORIGEN', NULL;
SET @lat = (SELECT MAX(ID_CORRIDA) FROM ops.CORRIDA WHERE PROCESO = 'ASIG');
SET @rl = CONCAT(@pend, '|', CASE WHEN @ra LIKE N'ASIGNACION OK (corrida %, base del 09/12/2026: BASE MAESTRA_CONSUMO 09-12-2026 - SERTEC.csv)%' THEN 'OK' ELSE @ra END, '|',
                 (SELECT CONCAT(CONVERT(CHAR(10), FECHA_PROCESO, 23), ':', ESTATUS, ':', ORIGEN) FROM ops.CORRIDA WHERE ID_CORRIDA = @lat), '|',
                 (SELECT STRING_AGG(CONCAT(CODIGO, ':', ESTATUS), ',') WITHIN GROUP (ORDER BY CODIGO) FROM ops.ARCHIVO_CARGADO WHERE ID_CORRIDA = @lat), '|',
                 (SELECT COUNT(*) FROM ops.BITACORA WHERE ID_CORRIDA = @lat AND PASO = 'ASIG BASE ATRASADA'), '|',
                 (SELECT COUNT(*) FROM mail.ENVIO WHERE ID_CORRIDA = @lat AND PLANTILLA = 'HALLAZGO_486' AND ASUNTO LIKE N'%atrasada%'));
/* La siguiente vuelta ya no la vuelve a correr */
EXEC ops.sp_paso_asignacion @fecha = '2026-12-10', @resultado = @ra OUTPUT;
SET @rl = CONCAT(@rl, '|', @ra);
BEGIN TRY EXEC ops.sp_revertir_corrida @lat, @confirmar = 1; END TRY BEGIN CATCH END CATCH;
UPDATE cfg.ARCHIVO SET RUTA = @ruta_con WHERE CLIENTE = '486' AND CODIGO = 'MAESTRA_CONSUMO';
UPDATE cfg.PARAMETRO SET VALOR = @p_ret WHERE CLIENTE = '486' AND CLAVE = 'RETIRO_AUTOMATICO';
UPDATE cfg.PARAMETRO SET VALOR = @p_exp WHERE CLIENTE = '486' AND CLAVE = 'EXPORTAR_AUTOMATICO';
EXEC pru.sp_igual N'PASO ASIGNACION: base atrasada con la fecha de su nombre, sola, sin tocar los campos de la actualización, con hallazgo y una sola vez',
     N'MAESTRA_CONSUMO:2026-12-09|OK|2026-12-09:OK:JOB|MAESTRA_CONSUMO:CARGADO|1|1|SIN BASES NUEVAS', @rl;
GO

/* ---------------------------------------------------------------------
   CONTROLES (dic-2026): bloqueo del job, archivo a medio copiar, volumen contra la base anterior,
   cuadre de conteos, recuento de archivos en disco, verificación en CYBER e historial (parámetros y DAT)
   --------------------------------------------------------------------- */
/* Bloqueo: un paso que falla bloquea; los pasos 1 a 4 no hacen nada hasta liberar; el 5 (correos) sigue */
DECLARE @cb INT = (SELECT MAX(ID_CORRIDA) FROM ops.CORRIDA), @b1 NVARCHAR(400), @b3 NVARCHAR(2000), @b4 NVARCHAR(400), @b5 NVARCHAR(400),
        @bl NVARCHAR(400) = N'', @bd BIGINT, @bq BIT, @bq2 BIT, @br NVARCHAR(1000), @nb0 INT, @bd0 BIGINT = (SELECT MAX(ID) FROM ops.BITACORA);
UPDATE ops.JOB_BLOQUEO SET ACTIVO = 0 WHERE ACTIVO = 1;
SET @nb0 = (SELECT COUNT(*) FROM ops.JOB_BLOQUEO);
EXEC ops.sp_job_bloquear 'ASIGNACION', @cb, N'Prueba: asignación con error';
EXEC ops.sp_job_bloquear 'ARRIBO', @cb, N'Prueba: segundo bloqueo (no se anota)';
EXEC ops.sp_paso_actualizacion @fecha = '2031-01-07', @resultado = @b1 OUTPUT;
EXEC ops.sp_paso_asignacion @fecha = '2031-01-07', @resultado = @b3 OUTPUT;
EXEC ops.sp_paso_arribo @fecha = '2031-01-07', @resultado = @b4 OUTPUT;
EXEC ops.sp_paso_correos @resultado = @b5 OUTPUT;
BEGIN TRY EXEC ops.sp_liberar_job @motivo = N'corto'; END TRY BEGIN CATCH SET @bl = CAST(ERROR_NUMBER() AS NVARCHAR(10)); END CATCH;
EXEC ops.sp_liberar_job @motivo = N'Prueba: se revisó la base y se corrigió';
EXEC ops.sp_paso_asignacion @fecha = '2031-01-07', @resultado = @b3 OUTPUT;
SET @br = CONCAT(CASE WHEN @b1 LIKE N'BLOQUEADO desde % (paso ASIGNACION, corrida %): Prueba: asignación con error' THEN 'B1' ELSE @b1 END, '|',
                 CASE WHEN @b4 LIKE N'BLOQUEADO%' THEN 'B4' ELSE @b4 END, '|',
                 CASE WHEN @b5 LIKE N'BLOQUEADO%' THEN @b5 ELSE 'CORREOS' END, '|', @bl, '|',
                 (SELECT COUNT(*) FROM ops.JOB_BLOQUEO) - @nb0, '|',
                 (SELECT CONCAT(ACTIVO, ':', CASE WHEN LIBERADO_POR = ORIGINAL_LOGIN() THEN 'USR' ELSE LIBERADO_POR END, ':', MOTIVO_LIBERA) FROM ops.JOB_BLOQUEO WHERE ID = (SELECT MAX(ID) FROM ops.JOB_BLOQUEO)), '|',
                 (SELECT COUNT(*) FROM ops.BITACORA WHERE ID > @bd0 AND ID_CORRIDA = @cb AND PASO IN ('JOB BLOQUEADO', 'JOB LIBERADO')), '|',
                 SIGN((SELECT COUNT(*) FROM mail.ENVIO WHERE ID_CORRIDA = @cb AND PLANTILLA = 'HALLAZGO_486' AND ASUNTO LIKE N'%bloqueado%')), '|',
                 CASE WHEN @b3 LIKE N'BLOQUEADO%' THEN @b3 ELSE 'LIBRE' END);
EXEC pru.sp_igual N'BLOQUEO: un paso con error bloquea el job; los pasos 1 a 4 esperan, correos sigue; se libera con motivo y queda quién',
     N'B1|B4|CORREOS|50950|1|0:USR:Prueba: se revisó la base y se corrigió|2|1|LIBRE', @br;

/* Errores que bloquean aunque la corrida siga (gescar) y los que solo avisan (teléfonos) */
SET @bd = (SELECT MAX(ID) FROM ops.BITACORA);
EXEC ops.sp_log @cb, 'TEL DIFERENCIA', 'ERROR', NULL, N'Prueba: teléfonos (solo avisa)';
EXEC ops.sp_job_revisar @bd, 'ARRIBO', @bq OUTPUT;
EXEC ops.sp_log @cb, 'GESCAR SIN TELEFONO', 'ERROR', NULL, N'Prueba: gescar sin generar';
EXEC ops.sp_job_revisar @bd, 'ARRIBO', @bq2 OUTPUT;
SET @br = CONCAT(@bq, '|', @bq2, '|', CASE WHEN ops.fn_job_bloqueo() LIKE N'%GESCAR SIN TELEFONO (corrida %): Prueba: gescar sin generar' THEN 'GESCAR' ELSE ops.fn_job_bloqueo() END);
EXEC ops.sp_liberar_job @motivo = N'Prueba: gescar regenerados a mano';
DELETE FROM ops.BITACORA WHERE ID > @bd AND ID_CORRIDA = @cb AND MENSAJE LIKE N'%Prueba:%';
EXEC pru.sp_igual N'BLOQUEO: el error de gescar bloquea aunque la corrida siga; el de teléfonos solo avisa', N'0|1|GESCAR', @br;
GO

/* Archivo a medio copiar y volumen contra la base anterior del mismo segmento (asignación a mano) */
DECLARE @rc NVARCHAR(400) = (SELECT RUTA FROM cfg.ARCHIVO WHERE CLIENTE = '486' AND CODIGO = 'MAESTRA_CONSUMO'),
        @ia INT = (SELECT ID_ARCHIVO FROM cfg.ARCHIVO WHERE CLIENTE = '486' AND CODIGO = 'MAESTRA_CONSUMO'),
        @arch NVARCHAR(400) = N'/datos/asig_atrasada/BASE MAESTRA_CONSUMO 09-12-2026 - SERTEC.csv',
        @k NVARCHAR(100), @mn INT, @e1 INT = 0, @e2 INT = 0, @c2 INT, @c3 INT, @rv NVARCHAR(1000) = N'', @nl INT, @nl0 INT;
SET @k = CONCAT(N'BANBAJ_ARCH_', @ia);
EXEC ops.sp_archivo_minutos N'/datos/asig_atrasada/', N'BASE MAESTRA_CONSUMO 09-12-2026 - SERTEC.csv', @mn OUTPUT;
EXEC sp_set_session_context N'BANBAJ_FORZAR', N'1';
EXEC sp_set_session_context @k, @arch;
IF @mn IS NOT NULL
BEGIN
    UPDATE cfg.PARAMETRO SET VALOR = '100000000' WHERE CLIENTE = '486' AND CLAVE = 'ARCHIVO_MIN_ESTABLE';
    BEGIN TRY EXEC ops.sp_asignacion_486 @fecha = '2026-12-09'; END TRY BEGIN CATCH SET @e1 = ERROR_NUMBER(); END CATCH;
    UPDATE cfg.PARAMETRO SET VALOR = '0' WHERE CLIENTE = '486' AND CLAVE = 'ARCHIVO_MIN_ESTABLE';
END;
/* Primero una corrida OK con esta base (será "la anterior" del segmento); cuadra sus conteos */
BEGIN TRY EXEC ops.sp_asignacion_486 @fecha = '2026-12-09', @id_corrida = @c3 OUTPUT; END TRY BEGIN CATCH SET @rv = ERROR_MESSAGE(); END CATCH;
/* La misma base pidiendo 10 veces la anterior: se detiene */
UPDATE cfg.PARAMETRO SET VALOR = '1000' WHERE CLIENTE = '486' AND CLAVE = 'ASIG_MIN_PCT_BASE_ANTERIOR';
BEGIN TRY EXEC ops.sp_asignacion_486 @fecha = '2026-12-09'; END TRY BEGIN CATCH SET @e2 = ERROR_NUMBER(); END CATCH;
SET @c2 = (SELECT MAX(ID_CORRIDA) FROM ops.CORRIDA WHERE PROCESO = 'ASIG');
/* Aceptada para esa sesión: ya no se detiene (se revisa en la bitácora que no haya error de volumen) */
EXEC sp_set_session_context N'BANBAJ_ACEPTA_VOLUMEN', N'1';
DECLARE @c4 INT, @e4 INT = 0;
BEGIN TRY EXEC ops.sp_asignacion_486 @fecha = '2026-12-09', @id_corrida = @c4 OUTPUT; END TRY BEGIN CATCH SET @e4 = ERROR_NUMBER(); END CATCH;
EXEC sp_set_session_context N'BANBAJ_ACEPTA_VOLUMEN', NULL;
EXEC sp_set_session_context N'BANBAJ_FORZAR', NULL;
EXEC sp_set_session_context @k, NULL;
UPDATE cfg.PARAMETRO SET VALOR = '0' WHERE CLIENTE = '486' AND CLAVE = 'ASIG_MIN_PCT_BASE_ANTERIOR';
SET @rv = CONCAT(CASE WHEN @mn IS NULL THEN 'SIN FECHA' WHEN @e1 = 50026 THEN 'COPIANDOSE' ELSE CONCAT('?', @e1) END, '|', @e2, '|',
                 (SELECT CONCAT(c.ESTATUS, ':', a.ESTATUS) FROM ops.CORRIDA c JOIN ops.ARCHIVO_CARGADO a ON a.ID_CORRIDA = c.ID_CORRIDA AND a.ID_ARCHIVO = @ia WHERE c.ID_CORRIDA = @c2), '|',
                 ISNULL((SELECT CONCAT(ESTATUS, ':', REGISTROS) FROM ops.BITACORA WHERE ID_CORRIDA = @c3 AND PASO = 'CUADRE CORRIDA'), @rv), '|',
                 CASE WHEN @e4 = 0 AND NOT EXISTS (SELECT 1 FROM ops.BITACORA WHERE ID_CORRIDA = @c4 AND ESTATUS = 'ERROR' AND MENSAJE LIKE N'%ASIG_MIN_PCT_BASE_ANTERIOR%')
                      THEN 'ACEPTADA' ELSE CONCAT('?', @e4) END);
SET @rv = REPLACE(@rv, CONCAT(':', (SELECT REGISTROS FROM ops.BITACORA WHERE ID_CORRIDA = @c3 AND PASO = 'CUADRE CORRIDA'), '|'), ':DAT|');
BEGIN TRY EXEC ops.sp_revertir_corrida @c4, @confirmar = 1; END TRY BEGIN CATCH END CATCH;
BEGIN TRY EXEC ops.sp_revertir_corrida @c3, @confirmar = 1; END TRY BEGIN CATCH END CATCH;
/* Recuento de renglones en disco: encabezado + 2 cuentas; un archivo que no existe no se puede leer */
EXEC ops.sp_archivo_contar_lineas @arch, @nl OUTPUT;
EXEC ops.sp_archivo_contar_lineas N'/datos/no_existe.txt', @nl0 OUTPUT;
SET @rv = CONCAT(@rv, '|', @nl, '|', ISNULL(CAST(@nl0 AS VARCHAR(10)), 'NULL'));
SET @rc = CONCAT(CASE WHEN @mn IS NULL THEN 'SIN FECHA' ELSE 'COPIANDOSE' END, '|50027|ERROR:ERROR|OK:DAT|ACEPTADA|3|NULL');   -- EXEC no acepta expresiones
EXEC pru.sp_igual N'CONTROLES: archivo copiándose se detiene; base con muy pocas cuentas se detiene; aceptada cuadra sus conteos; recuento en disco',
     @rc, @rv;
GO

/* Cuadre de conteos: una cuenta del layout que no quedó en el DAT ni en devolución ni de baja detiene la corrida */
DECLARE @cq INT, @eq INT = 0, @mq NVARCHAR(4000);
EXEC ops.sp_corrida_iniciar '486', 'ASIG', '2031-01-08', NULL, @cq OUTPUT;
INSERT INTO stg.LAYOUT_486 (CUENTA, RIESGO, SEGMENTO2, ID_CORRIDA, ORIGEN) VALUES ('ZZ999', 'ZZ9999999', 'CONSUMO', @cq, 'PRUEBA');
BEGIN TRY EXEC ops.sp_cuadre_corrida @cq; END TRY BEGIN CATCH SET @eq = ERROR_NUMBER(); SET @mq = ERROR_MESSAGE(); END CATCH;
DELETE FROM stg.LAYOUT_486 WHERE ID_CORRIDA = @cq;
EXEC ops.sp_corrida_finalizar @cq, 'CANCELADA', N'Prueba de cuadre';
SET @mq = CONCAT(@eq, '|', CASE WHEN @mq LIKE N'%1 cuenta(s) de la base no quedaron%' THEN 1 ELSE 0 END, '|',
                 CASE WHEN @mq LIKE N'%El SCBSDOS trae 0 líneas%' THEN 1 ELSE 0 END, '|',
                 CASE WHEN @mq LIKE N'%en el layout hay 1 + 0 excluidas%' THEN 1 ELSE 0 END, CASE WHEN @eq <> 50960 THEN N' ' + @mq END);
EXEC pru.sp_igual N'CUADRE CORRIDA: cuenta perdida, SCBSDOS distinto del DAT y layout distinto de lo leído detienen la corrida',
     N'50960|1|1|1', @mq;
GO

/* Verificación en CYBER (con lo que ya está en stg.CYBER_VERIFICA, sin servidor vinculado) */
DECLARE @cv INT, @v1 NVARCHAR(400), @v2 NVARCHAR(400), @v3 NVARCHAR(400), @rcv NVARCHAR(2000);
EXEC ops.sp_corrida_iniciar '486', 'ACT', '2031-01-06', NULL, @cv OUTPUT;
EXEC ops.sp_corrida_finalizar @cv, 'OK', N'Prueba: verificación en CYBER';
INSERT INTO ops.CYBER_SCRIPT (ID_CORRIDA, SCRIPT, NUM, SENTENCIA) VALUES
    (@cv, 'ACT_SALDOS', 1, N'update RCVRY.delqmst set DMCURBAL=''000000001234.50'' ,dmbphone=''TRAMO 1'' Where dmacctg=''1'' And dmacct=''486-1'';'),
    (@cv, 'ACT_SALDOS', 2, N'update RCVRY.delqmst set DMCURBAL=''000000000100.00'' ,dmbphone=''TRAMO 2'' Where dmacctg=''1'' And dmacct=''486-2'';'),
    (@cv, 'ACT_SALDOS', 3, N'commit;'),
    (@cv, 'ACT_PVS_REE', 1, N'update RCVRY.uda1 set u1arcod1=''P1'' ,u1arcod3='''' Where u1acct=''486-1'';'),
    (@cv, 'ACT_PVS_REE', 2, N'update RCVRY.uda1 set u1ext2='''' Where u1acct=''486-1'';'),
    (@cv, 'RETIRO', 1, N'update RCVRY.delqmst set dmstatus=''R'' where dmacctg=''1'' and dmacct=''486-9'';');
EXEC ops.sp_log @cv, 'ACT CYBER ACT_SALDOS', 'OK', 2, N'Prueba';
EXEC ops.sp_log @cv, 'ACT CYBER ACT_PVS_REE', 'OK', 1, N'Prueba';
EXEC ops.sp_log @cv, 'RETIRO CYBER', 'OK', 1, N'Prueba';
TRUNCATE TABLE stg.CYBER_VERIFICA;
INSERT INTO stg.CYBER_VERIFICA (CUENTA2, DMCURBAL, DMAMTDLQ, DMBPHONE, U1PAGMIN, U1ARCOD1, DMSTATUS) VALUES
    ('486-1', '1234.5', NULL, 'TRAMO 1', NULL, 'P1', NULL),
    ('486-2', '99', NULL, 'TRAMO 2', NULL, NULL, NULL),          -- el saldo no quedó
    ('486-9', NULL, NULL, NULL, NULL, NULL, 'R');
EXEC ops.sp_cyber_verificar @cv, @sin_bajar = 1, @resultado = @v1 OUTPUT;
UPDATE stg.CYBER_VERIFICA SET DMCURBAL = '100' WHERE CUENTA2 = '486-2';      -- se corrió a mano
EXEC ops.sp_cyber_verificar @cv, @sin_bajar = 1, @resultado = @v2 OUTPUT;
DELETE FROM stg.CYBER_VERIFICA WHERE CUENTA2 = '486-9';                      -- el retiro no quedó
EXEC ops.sp_cyber_verificar @cv, @scripts = 'RETIRO', @sin_bajar = 1, @resultado = @v3 OUTPUT;
SET @rcv = CONCAT(CASE WHEN @v1 LIKE N'CYBER SIN APLICAR: %ACT_SALDOS: 1 de 2 bien, 1 SIN APLICAR%' THEN 'SIN APLICAR' ELSE @v1 END, '|', @v2, '|',
                  CASE WHEN @v3 LIKE N'CYBER SIN APLICAR: RETIRO: 0 de 1 bien, 1 SIN APLICAR%' THEN 'RETIRO' ELSE @v3 END, '|',
                  (SELECT STRING_AGG(CONCAT(ESTATUS, ':', REGISTROS), ',') WITHIN GROUP (ORDER BY ID) FROM ops.BITACORA WHERE ID_CORRIDA = @cv AND PASO = 'CYBER VERIFICADO'), '|',
                  SIGN((SELECT COUNT(*) FROM mail.ENVIO WHERE ID_CORRIDA = @cv AND PLANTILLA = 'HALLAZGO_486' AND ASUNTO LIKE N'%sin aplicar%')), '|',
                  ops.fn_sql_valor(N'update RCVRY.delqmst set DMCURBAL=''000000001234.50'' ,dmbphone=''TRAMO 1'' Where dmacctg=''1'' And dmacct=''486-1'';', 'dmbphone'));
DELETE FROM ops.CYBER_SCRIPT WHERE ID_CORRIDA = @cv;
TRUNCATE TABLE stg.CYBER_VERIFICA;
EXEC pru.sp_igual N'CYBER VERIFICADO: compara lo mandado con lo que quedó en CYBER (saldo, PVS, retiro) y avisa para correrlo a mano',
     N'SIN APLICAR|CYBER VERIFICADO|RETIRO|AVISO:1,OK:4,AVISO:1|1|TRAMO 1', @rcv;
GO

/* Historial: parámetros (trigger) y log del DAT: lo hecho a mano campo por campo (también por SQL dinámico); lo de una corrida, resumen */
DECLARE @pv NVARCHAR(100) = (SELECT VALOR FROM cfg.PARAMETRO WHERE CLIENTE = '486' AND CLAVE = 'ASIG_DIAS_ATRAS'),
        @rg VARCHAR(35) = (SELECT MIN(RIESGO) FROM dat.DAT_486), @n0 INT = (SELECT ISNULL(MAX(ID), 0) FROM ops.DAT_CAMBIO_DIRECTO), @rh NVARCHAR(2000),
        @nom VARCHAR(20), @esp NVARCHAR(2000);
SET @nom = (SELECT NOMBRE2 FROM dat.DAT_486 WHERE RIESGO = @rg);
UPDATE cfg.PARAMETRO SET VALOR = N'7' WHERE CLIENTE = '486' AND CLAVE = 'ASIG_DIAS_ATRAS';
UPDATE cfg.PARAMETRO SET VALOR = @pv WHERE CLIENTE = '486' AND CLAVE = 'ASIG_DIAS_ATRAS';
UPDATE dat.DAT_486 SET NOMBRE2 = 'PRUEBA LOG' WHERE RIESGO = @rg;                                                  -- a mano
EXEC sp_executesql N'UPDATE dat.DAT_486 SET NOMBRE2 = @v WHERE RIESGO = @r', N'@v VARCHAR(20), @r VARCHAR(35)', @v = @nom, @r = @rg;   -- SQL dinámico: también
EXEC sp_set_session_context N'BANBAJ_CORRIDA', 999999;
UPDATE dat.DAT_486 SET SDO_ACT = SDO_ACT WHERE RIESGO = @rg;                                                       -- dentro de una corrida: resumen
EXEC sp_set_session_context N'BANBAJ_CORRIDA', NULL;
SET @rh = CONCAT((SELECT STRING_AGG(CONCAT(ANTES, '>', DESPUES, ':', OPERACION), ',') WITHIN GROUP (ORDER BY ID)
                  FROM (SELECT TOP (2) * FROM cfg.PARAMETRO_HISTORIAL WHERE CLAVE = 'ASIG_DIAS_ATRAS' ORDER BY ID DESC) h), '|',
                 (SELECT STRING_AGG(CONCAT(c.ORIGEN, ':', c.OPERACION, ':', c.FILAS, ':', c.COLUMNAS, ':', ISNULL(CAST(c.DETALLE AS VARCHAR(10)), '-'), ':',
                                           CASE WHEN c.USUARIO = ORIGINAL_LOGIN() THEN 'USR' ELSE c.USUARIO END, ':',
                                           CASE WHEN c.ORIGEN = 'MANUAL' AND c.SENTENCIA LIKE N'%PRUEBA LOG%' THEN 'SENT' WHEN c.ORIGEN = 'CORRIDA' AND c.SENTENCIA IS NULL THEN CONCAT('C', c.ID_CORRIDA) ELSE '?' END), ',')
                         WITHIN GROUP (ORDER BY c.ID)
                  FROM ops.DAT_CAMBIO_DIRECTO c WHERE c.ID > @n0), '|',
                 (SELECT STRING_AGG(CONCAT(CASE WHEN d.RIESGO = @rg THEN 'RIESGO' ELSE d.RIESGO END, ':', d.CAMPO, ':', ISNULL(d.ANTES, '(nulo)'), '>', ISNULL(d.DESPUES, '(nulo)')), ',')
                         WITHIN GROUP (ORDER BY d.ID)
                  FROM ops.DAT_CAMBIO_DETALLE d JOIN ops.DAT_CAMBIO_DIRECTO c ON c.ID = d.ID_CAMBIO WHERE c.ID > @n0));
SET @esp = CONCAT(@pv, N'>7:CAMBIO,7>', @pv, N':CAMBIO|MANUAL:UPDATE:1:NOMBRE2:1:USR:SENT,MANUAL:UPDATE:1:NOMBRE2:1:USR:SENT,CORRIDA:UPDATE:1:SDO_ACT:-:USR:C999999|',
                  N'RIESGO:NOMBRE2:', ISNULL(@nom, N'(nulo)'), N'>PRUEBA LOG,RIESGO:NOMBRE2:PRUEBA LOG>', ISNULL(@nom, N'(nulo)'));
EXEC pru.sp_igual N'LOG DEL DAT: lo hecho a mano (también SQL dinámico) queda con quién, qué ejecutó y cada campo antes y después; en una corrida solo el resumen',
     @esp, @rh;
GO

/* ---------------------------------------------------------------------
   CONTROLES 2 (dic-2026): conciliación DAT contra CYBER, cierre del día, retención y restauración
   --------------------------------------------------------------------- */
/* Conciliación DAT contra CYBER (con lo que ya está en stg.CYBER_DELQMST_ACT) */
DECLARE @falta NVARCHAR(28) = (SELECT TOP (1) CUENTA2 FROM dat.DAT_486 d WHERE CUENTA2 IS NOT NULL
                                 AND NOT EXISTS (SELECT 1 FROM ops.ARRIBO_PENDIENTE p WHERE p.CUENTA = d.CUENTA2) ORDER BY CUENTA2),
        @r1 NVARCHAR(400), @r2 NVARCHAR(400), @rc NVARCHAR(2000), @c INT = (SELECT MAX(ID_CORRIDA) FROM ops.CORRIDA);
TRUNCATE TABLE stg.CYBER_DELQMST_ACT;
INSERT INTO stg.CYBER_DELQMST_ACT (CUENTA) SELECT CUENTA2 FROM dat.DAT_486 WHERE CUENTA2 IS NOT NULL AND CUENTA2 <> @falta;
INSERT INTO stg.CYBER_DELQMST_ACT (CUENTA) VALUES (N'486-999999');
EXEC ops.sp_conciliar_cyber @fecha = '2031-02-03', @sin_bajar = 1, @resultado = @r1 OUTPUT;
SET @rc = CONCAT(CASE WHEN @r1 LIKE N'DIFERENCIAS: 1 activas en CYBER que no están en el DAT · 1 del DAT que no están activas en CYBER%' THEN 'DIF' ELSE @r1 END, '|',
                 (SELECT STRING_AGG(CONCAT(TIPO, ':', CASE WHEN CUENTA2 = @falta THEN 'FALTA' ELSE CUENTA2 END, ':', MOTIVO), ',') WITHIN GROUP (ORDER BY TIPO)
                  FROM ops.CONCILIACION WHERE FECHA = '2031-02-03' AND TIPO <> 'PENDIENTE'), '|',
                 (SELECT CONCAT(SOLO_CYBER, ':', SOLO_DAT) FROM ops.CONCILIACION_RESUMEN WHERE FECHA = '2031-02-03'), '|',
                 SIGN((SELECT COUNT(*) FROM mail.ENVIO WHERE ID_CORRIDA = @c AND PLANTILLA = 'HALLAZGO_486' AND ASUNTO LIKE N'%Conciliaci%')));
INSERT INTO stg.CYBER_DELQMST_ACT (CUENTA) VALUES (@falta);
DELETE FROM stg.CYBER_DELQMST_ACT WHERE CUENTA = N'486-999999';
EXEC ops.sp_conciliar_cyber @fecha = '2031-02-03', @sin_bajar = 1, @resultado = @r2 OUTPUT;
SET @rc = CONCAT(@rc, '|', CASE WHEN @r2 LIKE N'CONCILIADO: DAT % · CYBER %' THEN 'CONCILIADO' ELSE @r2 END);
DELETE FROM ops.CONCILIACION WHERE FECHA = '2031-02-03';
DELETE FROM ops.CONCILIACION_RESUMEN WHERE FECHA = '2031-02-03';
TRUNCATE TABLE stg.CYBER_DELQMST_ACT;
EXEC pru.sp_igual N'CONCILIACION: cuentas activas en CYBER que no están en el DAT y al revés, con hallazgo; sin diferencias queda conciliado',
     N'DIF|SOLO_CYBER:486-999999:No está en Banbaj,SOLO_DAT:FALTA:No está activa en CYBER|1:1|1|CONCILIADO', @rc;
GO

/* Cierre del día: un correo con corridas, pendientes, bloqueos, lo hecho a mano, errores y controles; una vez al día */
DECLARE @hoy DATE = CAST(GETDATE() AS DATE), @x1 NVARCHAR(400), @x2 NVARCHAR(400), @x3 NVARCHAR(400), @x4 NVARCHAR(400), @rx NVARCHAR(2000), @n0 INT;
DELETE FROM ops.CIERRE_DIARIO WHERE FECHA = @hoy;
SET @n0 = (SELECT COUNT(*) FROM mail.ENVIO WHERE PLANTILLA = 'CIERRE_DIARIO_486');
EXEC ops.sp_paso_cierre @fecha = @hoy, @hora = '08:00', @resultado = @x1 OUTPUT;
EXEC ops.sp_cierre_diario @fecha = @hoy, @resultado = @x2 OUTPUT;
EXEC ops.sp_cierre_diario @fecha = @hoy, @resultado = @x3 OUTPUT;
EXEC ops.sp_paso_cierre @fecha = @hoy, @hora = '21:45', @resultado = @x4 OUTPUT;
SET @rx = CONCAT(@x1, '|', CASE WHEN @x2 LIKE N'CIERRE ENVIADO: % corridas · % errores · % con pendientes · %' THEN 'ENVIADO' ELSE @x2 END, '|', @x3, '|', @x4, '|',
                 (SELECT COUNT(*) FROM mail.ENVIO WHERE PLANTILLA = 'CIERRE_DIARIO_486') - @n0, '|',
                 (SELECT TOP (1) CONCAT(CASE WHEN ASUNTO LIKE N'Banbaj 486: cierre del día __/__/____' THEN 'ASUNTO' ELSE ASUNTO END, ':',
                                        CASE WHEN CUERPO LIKE N'%Qué llegó y qué corrió%<table%Controles%Conciliación DAT contra CYBER%' THEN 'CUERPO' ELSE 'SIN CUERPO' END)
                  FROM mail.ENVIO WHERE PLANTILLA = 'CIERRE_DIARIO_486' ORDER BY ID DESC), '|',
                 (SELECT COUNT(*) FROM ops.CIERRE_DIARIO WHERE FECHA = @hoy));
EXEC pru.sp_igual N'CIERRE: el paso 6 espera la hora, el correo de cierre sale una vez con corridas, controles y conciliación',
     N'CIERRE A LAS 21:30|ENVIADO|CIERRE YA ENVIADO|CIERRE YA ENVIADO|1|ASUNTO:CUERPO|1', @rx;
GO

/* Retención y prueba de restauración */
DECLARE @c1 INT = (SELECT MIN(ID_CORRIDA) FROM ops.CORRIDA), @ini DATETIME2(0), @f INT, @rm NVARCHAR(2000), @m0 INT = (SELECT ISNULL(MAX(ID), 0) FROM ops.MANTENIMIENTO);
SET @ini = (SELECT INICIO FROM ops.CORRIDA WHERE ID_CORRIDA = @c1);
UPDATE ops.CORRIDA SET INICIO = '2024-01-02' WHERE ID_CORRIDA = @c1;                              -- corrida vieja (sin respaldo vigente)
INSERT INTO ops.SALIDA_LINEA (ID_CORRIDA, ARCHIVO, NUM, LINEA) VALUES (@c1, 'PRUEBA_RET', 1, N'línea vieja');
EXEC ops.sp_log @c1, 'PRUEBA RETENCION', 'OK', NULL, N'Prueba: bitácora vieja';
EXEC ops.sp_retencion @confirmar = 0;
SET @rm = CONCAT((SELECT COUNT(*) FROM ops.SALIDA_LINEA WHERE ID_CORRIDA = @c1 AND ARCHIVO = 'PRUEBA_RET'), '|');
EXEC ops.sp_retencion @confirmar = 1;
SET @rm = CONCAT(@rm, (SELECT COUNT(*) FROM ops.SALIDA_LINEA WHERE ID_CORRIDA = @c1), '|',
                 (SELECT COUNT(*) FROM ops.BITACORA WHERE ID_CORRIDA = @c1), '|',
                 (SELECT COUNT(*) FROM ops.CORRIDA WHERE ID_CORRIDA = @c1), '|',
                 (SELECT COUNT(*) FROM ops.MANTENIMIENTO WHERE ID > @m0 AND RESULTADO = 'BORRADO' AND REVISION = N'Retención: ops.SALIDA_LINEA'));
UPDATE ops.CORRIDA SET INICIO = @ini WHERE ID_CORRIDA = @c1;
EXEC ops.sp_probar_restauracion @fallas = @f OUTPUT;
SET @rm = CONCAT(@rm, '|', (SELECT STRING_AGG(CONCAT(REVISION, ':', RESULTADO), ',') WITHIN GROUP (ORDER BY ID)
                            FROM ops.MANTENIMIENTO WHERE ID > @m0 AND REVISION NOT LIKE N'Retención%'), '|', @f);
EXEC ops.sp_mantenimiento @confirmar = 0;
SET @rm = CONCAT(@rm, '|', (SELECT TOP (1) CONCAT(ESTATUS, ':', SIGN(REGISTROS)) FROM ops.BITACORA WHERE PASO = 'MANTENIMIENTO' ORDER BY ID DESC), '|',
                 SIGN((SELECT COUNT(*) FROM mail.ENVIO WHERE PLANTILLA = 'HALLAZGO_486' AND ASUNTO LIKE N'%Mantenimiento con fallas%')));
EXEC pru.sp_igual N'MANTENIMIENTO: retención borra lo viejo sin tocar las corridas; el respaldo del DAT se restaura en una copia; sin respaldo de la base avisa',
     N'1|0|0|1|1|Restaurar el último respaldo del DAT:OK,Respaldo completo de la base:FALLA|1|AVISO:1|1', @rm;
GO

/* Respaldo de la base en RESPALDO_BD_RUTA y restauración de verdad en una base temporal */
DECLARE @rr NVARCHAR(400), @ff INT, @m1 INT = (SELECT ISNULL(MAX(ID), 0) FROM ops.MANTENIMIENTO), @rb NVARCHAR(2000),
        @ruta0 NVARCHAR(400) = (SELECT VALOR FROM cfg.PARAMETRO WHERE CLIENTE = '486' AND CLAVE = 'RESPALDO_BD_RUTA');
UPDATE cfg.PARAMETRO SET VALOR = N'/var/opt/mssql/data/respaldos_ci/' WHERE CLIENTE = '486' AND CLAVE = 'RESPALDO_BD_RUTA';
EXEC ops.sp_respaldar_bd @resultado = @rr OUTPUT;
EXEC ops.sp_probar_restauracion @fallas = @ff OUTPUT;
SET @rb = CONCAT(CASE WHEN @rr LIKE CONCAT(N'RESPALDO OK: /var/opt/mssql/data/respaldos_ci/', DB_NAME(), N'_FULL_%.bak') THEN 'RESPALDO OK' ELSE @rr END, '|',
                 (SELECT STRING_AGG(CONCAT(REVISION, ':', RESULTADO), ',') WITHIN GROUP (ORDER BY ID) FROM ops.MANTENIMIENTO WHERE ID > @m1), '|', @ff, '|',
                 ISNULL(DB_ID(DB_NAME() + N'_PRUEBA_RESTAURA'), 0), '|',
                 CASE WHEN (SELECT TOP (1) DETALLE FROM ops.MANTENIMIENTO WHERE ID > @m1 AND REVISION = N'Restaurar el respaldo de la base') LIKE N'%DBCC CHECKDB sin errores, DAT con % cuentas%' THEN 'CHECKDB' ELSE
                      (SELECT TOP (1) DETALLE FROM ops.MANTENIMIENTO WHERE ID > @m1 AND REVISION = N'Restaurar el respaldo de la base') END);
UPDATE cfg.PARAMETRO SET VALOR = @ruta0 WHERE CLIENTE = '486' AND CLAVE = 'RESPALDO_BD_RUTA';
EXEC pru.sp_igual N'RESPALDO BD: respaldo completo verificado en RESPALDO_BD_RUTA; se restaura en una base temporal con CHECKDB y se borra',
     N'RESPALDO OK|Respaldo de la base:OK,Restaurar el último respaldo del DAT:OK,Respaldo completo de la base:OK,Restaurar el respaldo de la base:OK|0|0|CHECKDB', @rb;
GO

/* Administración de la base: modelo FULL, respaldo del log, comandos para restaurar a una hora, revisión, índices y vigilancia */
DECLARE @ruta0 NVARCHAR(400) = (SELECT VALOR FROM cfg.PARAMETRO WHERE CLIENTE = '486' AND CLAVE = 'RESPALDO_BD_RUTA'), @r1 NVARCHAR(400), @r2 NVARCHAR(400),
        @v1 NVARCHAR(1000), @v2 NVARCHAR(1000), @rd NVARCHAR(4000), @c INT = (SELECT MAX(ID_CORRIDA) FROM ops.CORRIDA), @h0 INT, @m0 INT = (SELECT ISNULL(MAX(ID), 0) FROM ops.MANTENIMIENTO);
DECLARE @cmd TABLE (ORDEN INT, COMANDO NVARCHAR(MAX));
DECLARE @rev TABLE (AREA NVARCHAR(30), REVISION NVARCHAR(120), RESULTADO VARCHAR(6), VALOR NVARCHAR(1000), ACCION NVARCHAR(1000));
UPDATE cfg.PARAMETRO SET VALOR = N'/var/opt/mssql/data/respaldos_ci/' WHERE CLIENTE = '486' AND CLAVE = 'RESPALDO_BD_RUTA';
ALTER DATABASE CURRENT SET RECOVERY SIMPLE;
EXEC ops.sp_respaldar_log @resultado = @r1 OUTPUT;                       -- con SIMPLE no hace nada
ALTER DATABASE CURRENT SET RECOVERY FULL;
EXEC ops.sp_respaldar_bd;
EXEC ops.sp_respaldar_log @resultado = @r2 OUTPUT;
INSERT INTO @cmd EXEC ops.sp_comandos_restaurar;
INSERT INTO @rev EXEC ops.sp_revision_dba;
DECLARE @adm NVARCHAR(400);
EXEC ops.sp_administracion_bd @indices = 1, @resultado = @adm OUTPUT;                  -- job "Banbaj 486 administrador BD"
SET @h0 = (SELECT COUNT(*) FROM mail.ENVIO WHERE PLANTILLA = 'HALLAZGO_486' AND ASUNTO LIKE N'%Vigilancia de Banbaj%');
EXEC ops.sp_vigilar_job @resultado = @v1 OUTPUT;
EXEC ops.sp_vigilar_job @resultado = @v2 OUTPUT;                          -- misma hora: no repite el correo
SET @rd = CONCAT(CASE WHEN @r1 LIKE N'MODELO SIMPLE%' THEN 'SIMPLE' ELSE @r1 END, '|',
                 CASE WHEN @r2 LIKE CONCAT(N'RESPALDO DE LOG OK: /var/opt/mssql/data/respaldos_ci/LOG/', DB_NAME(), N'_LOG_%.trn') THEN 'LOG OK' ELSE @r2 END, '|',
                 (SELECT CONCAT(SUM(CASE WHEN COMANDO LIKE N'RESTORE DATABASE % FROM DISK = %NORECOVERY%' THEN 1 ELSE 0 END), ':',
                                SUM(CASE WHEN COMANDO LIKE N'RESTORE LOG %' THEN 1 ELSE 0 END), ':',
                                SUM(CASE WHEN COMANDO LIKE N'RESTORE DATABASE % WITH RECOVERY;' THEN 1 ELSE 0 END)) FROM @cmd), '|',
                 (SELECT CONCAT(RESULTADO, ':', VALOR) FROM @rev WHERE REVISION = N'Modelo de recuperación'), '|',
                 (SELECT RESULTADO FROM @rev WHERE REVISION = N'Último respaldo del log'), '|',
                 SIGN((SELECT COUNT(*) FROM @rev WHERE AREA = N'Archivos')), SIGN((SELECT COUNT(*) FROM @rev WHERE AREA = N'Tablas')), '|',
                 (SELECT COUNT(*) FROM ops.MANTENIMIENTO WHERE ID > @m0 AND REVISION = N'Índices y estadísticas' AND RESULTADO = 'OK'), '|',
                 CASE WHEN @adm LIKE N'ADMINISTRADOR BD: % en FALLA · % con AVISO · índices revisados'
                           AND EXISTS (SELECT 1 FROM ops.BITACORA WHERE ID_CORRIDA = @c AND PASO = 'ADMINISTRADOR BD') THEN 'ADMIN' ELSE @adm END, '|',
                 CASE WHEN @v1 LIKE N'%Agente de SQL Server está%' THEN 'AGENTE' ELSE @v1 END, '|',
                 SIGN((SELECT COUNT(*) FROM mail.ENVIO WHERE PLANTILLA = 'HALLAZGO_486' AND ASUNTO LIKE N'%Vigilancia de Banbaj%') - @h0), '|',
                 (SELECT COUNT(*) FROM ops.BITACORA WHERE ID_CORRIDA = @c AND PASO = 'VIGILANCIA' AND MENSAJE LIKE N'VIGILANCIA %Agente%'));
ALTER DATABASE CURRENT SET RECOVERY SIMPLE;
UPDATE cfg.PARAMETRO SET VALOR = @ruta0 WHERE CLIENTE = '486' AND CLAVE = 'RESPALDO_BD_RUTA';
EXEC pru.sp_igual N'DBA: respaldo del log con FULL, comandos para restaurar a una hora, revisión de la base, índices y vigilancia del Agente (un aviso por hora)',
     N'SIMPLE|LOG OK|1:1:1|OK:FULL|OK|11|1|ADMIN|AGENTE|1|1', @rd;
GO

/* Diagnóstico del entorno: corre completo (sin escribir en disco ni consultar CYBER) */
DECLARE @dg NVARCHAR(4000) = N'OK';
BEGIN TRY EXEC ops.sp_diagnostico @escribir = 0, @cyber = 0; END TRY BEGIN CATCH SET @dg = CONCAT(ERROR_NUMBER(), N' ', ERROR_MESSAGE()); END CATCH;
EXEC pru.sp_igual N'DIAGNOSTICO: ops.sp_diagnostico corre sin errores (sin escribir ni consultar CYBER)', N'OK', @dg;
GO
/* Corrida en silencio (@sin_correos / @sin_cyber): sin correos a Operación y AEM (Asignaciones sí) y nada en CYBER */
DECLARE @cs INT, @n_om INT, @es_asig VARCHAR(20), @cserr INT, @csmsg NVARCHAR(4000), @csv NVARCHAR(400);
EXEC ops.sp_corrida_iniciar '486', 'PRUEBA', '2030-08-01', NULL, @cs OUTPUT;
EXEC ops.sp_corrida_silencio @cs, 1, 1;
EXEC mail.sp_enviar @plantilla = 'INICIO_ASIG_486', @id_corrida = @cs, @valores = N'{"CORRIDA":"1","HORA_LLEGADA":"x"}';
EXEC mail.sp_enviar @plantilla = 'DEVOLUCION_486_AEM', @id_corrida = @cs;
EXEC mail.sp_enviar @plantilla = 'HALLAZGO_486', @id_corrida = @cs, @valores = N'{"TITULO":"x","DETALLE":"x","ACCION":"x"}';
SET @n_om = (SELECT COUNT(*) FROM mail.ENVIO WHERE ID_CORRIDA = @cs AND ESTATUS = 'OMITIDO');
SET @es_asig = (SELECT TOP (1) ESTATUS FROM mail.ENVIO WHERE ID_CORRIDA = @cs AND PLANTILLA = 'HALLAZGO_486');
INSERT INTO ops.CYBER_SCRIPT (ID_CORRIDA, SCRIPT, NUM, SENTENCIA) VALUES (@cs, 'ACT_PVS_REE', 1, N'UPDATE RCVRY.X SET A = 1 WHERE B = 2;');
EXEC ops.sp_cyber_ejecutar @cs, 'ACT_PVS_REE';
UPDATE ops.CORRIDA SET PROCESO = 'ASIG' WHERE ID_CORRIDA = @cs;   -- el arribo es solo de asignaciones
BEGIN TRY EXEC ops.sp_arribar_cyber @cs, 'TELEFONOS'; END TRY BEGIN CATCH SELECT @cserr = ERROR_NUMBER(), @csmsg = ERROR_MESSAGE(); END CATCH;
SET @csv = CONCAT(@n_om, '|', IIF(@es_asig = 'OMITIDO', 'omitido', 'sale'), '|',
                  (SELECT COUNT(*) FROM ops.BITACORA WHERE ID_CORRIDA = @cs AND PASO = 'CYBER EJECUTA' AND ESTATUS = 'AVISO' AND MENSAJE LIKE N'ACT_PVS_REE: 1 sentencias NO ejecutadas en CYBER (corrida sin CYBER%'), '|',
                  @cserr, '|', (SELECT COUNT(*) FROM ops.BITACORA WHERE ID_CORRIDA = @cs AND PASO = 'SILENCIO'), '|',
                  (SELECT CONCAT(SIN_CORREOS, SIN_CYBER) FROM ops.CORRIDA WHERE ID_CORRIDA = @cs));
EXEC pru.sp_igual N'SILENCIO: sin correos a Operación y AEM (Asignaciones sí), nada se ejecuta en CYBER y el arribo se detiene', N'2|sale|1|50781|1|11', @csv;
UPDATE ops.CORRIDA SET PROCESO = 'PRUEBA' WHERE ID_CORRIDA = @cs;
EXEC ops.sp_corrida_finalizar @cs, 'OK', N'prueba silencio';
GO
/* Reportes a Operación (antes dat486.prg): DAT, teléfonos y correos en CSV con comillas, de la última asignación */
DECLARE @ra INT = (SELECT MAX(ID_CORRIDA) FROM ops.CORRIDA WHERE CLIENTE = '486' AND PROCESO = 'ASIG' AND ESTATUS = 'OK' AND EXISTS (SELECT 1 FROM ops.TELEFONO t WHERE t.ID_CORRIDA = ops.CORRIDA.ID_CORRIDA)),
        @rexp NVARCHAR(10) = cfg.fn_param('486', 'EXPORTAR_AUTOMATICO'), @rv NVARCHAR(1000), @rclave NVARCHAR(256);
UPDATE cfg.PARAMETRO SET VALOR = '0' WHERE CLIENTE = '486' AND CLAVE = 'EXPORTAR_AUTOMATICO';
/* Sin CYBER (en la prueba no hay servidor vinculado) no se generan: error y nada en SALIDA_LINEA */
DECLARE @rerr INT;
DELETE FROM ops.SALIDA_LINEA WHERE ID_CORRIDA = @ra AND ARCHIVO IN ('DAT_OPERACION', 'TEL_OPERACION', 'CORREO_OPERACION');
BEGIN TRY EXEC ops.sp_reportes_operacion @ra, @enviar = 0; END TRY BEGIN CATCH SET @rerr = ERROR_NUMBER(); END CATCH;
DECLARE @rv0 NVARCHAR(200) = CONCAT(@rerr, '|', (SELECT COUNT(*) FROM ops.SALIDA_LINEA WHERE ID_CORRIDA = @ra AND ARCHIVO = 'DAT_OPERACION'), '|',
    IIF(EXISTS (SELECT 1 FROM ops.BITACORA WHERE ID_CORRIDA = @ra AND PASO = 'REPORTES CYBER' AND ESTATUS = 'ERROR' AND MENSAJE LIKE N'No se mandaron los reportes a Operación: no se pudo bajar de CYBER%'), 1, 0));
EXEC pru.sp_igual N'REPORTES OPERACION: sin CYBER no se generan ni se mandan (error y hallazgo)', N'50571|0|1', @rv0;
/* A mano con @sin_cyber = 1 sí salen */
EXEC ops.sp_reportes_operacion @ra, @enviar = 0, @sin_cyber = 1;
SET @rv = CONCAT(
    IIF((SELECT COUNT(*) FROM ops.SALIDA_LINEA WHERE ID_CORRIDA = @ra AND ARCHIVO = 'DAT_OPERACION') = (SELECT COUNT(*) FROM dat.DAT_486 WHERE CLIENTE = '486'), 'dat=ok', 'dat=MAL'), '|',
    IIF((SELECT COUNT(*) FROM ops.SALIDA_LINEA WHERE ID_CORRIDA = @ra AND ARCHIVO = 'TEL_OPERACION')
        = (SELECT COUNT(*) FROM ops.TELEFONO t JOIN dat.DAT_486 d ON d.CUENTA2 = t.CUENTA2 AND d.CLIENTE = '486' WHERE t.ID_CORRIDA = @ra), 'tel=ok', 'tel=MAL'), '|',
    IIF((SELECT COUNT(*) FROM ops.SALIDA_LINEA WHERE ID_CORRIDA = @ra AND ARCHIVO = 'CORREO_OPERACION')
        = (SELECT COUNT(*) FROM ops.CORREO c JOIN dat.DAT_486 d ON d.CUENTA2 = c.CUENTA2 AND d.CLIENTE = '486' WHERE c.ID_CORRIDA = @ra), 'cor=ok', 'cor=MAL'), '|',
    (SELECT MIN((LEN(LINEA) - LEN(REPLACE(LINEA, N'","', N''))) / 3) FROM ops.SALIDA_LINEA WHERE ID_CORRIDA = @ra AND ARCHIVO = 'DAT_OPERACION'), '|',
    (SELECT MAX((LEN(LINEA) - LEN(REPLACE(LINEA, N'","', N''))) / 3) FROM ops.SALIDA_LINEA WHERE ID_CORRIDA = @ra AND ARCHIVO = 'TEL_OPERACION'), '|',
    (SELECT COUNT(*) FROM ops.SALIDA_LINEA WHERE ID_CORRIDA = @ra AND ARCHIVO = 'TEL_OPERACION' AND LINEA NOT LIKE N'"486-%","A","%'), '|',
    (SELECT COUNT(*) FROM ops.BITACORA WHERE ID_CORRIDA = @ra AND PASO = 'REPORTES OPERACION' AND ESTATUS = 'AVISO' AND MENSAJE LIKE N'%EXPORTAR_AUTOMATICO = 0%'));
UPDATE cfg.PARAMETRO SET VALOR = @rexp WHERE CLIENTE = '486' AND CLAVE = 'EXPORTAR_AUTOMATICO';
CREATE TABLE #reporte_clave (CLAVE NVARCHAR(100));
INSERT INTO #reporte_clave VALUES (N'Bj2026xyZZZ');
EXEC ops.sp_reporte_clave_zip '486', @rclave OUTPUT;
SET @rv = CONCAT(@rv, '|', @rclave);
DROP TABLE #reporte_clave;
EXEC pru.sp_igual N'REPORTES OPERACION: DAT, teléfonos y correos en CSV (61, 11 y 4 columnas) y contraseña del ZIP (8 caracteres)',
     N'dat=ok|tel=ok|cor=ok|60|10|0|1|Bj2026xy', @rv;
GO
/* El equipo de Asignaciones va en copia oculta en todo correo a otras listas (CORREO_CCO_EQUIPO) */
DECLARE @cc_redir NVARCHAR(400) = cfg.fn_param('486', 'CORREO_PRUEBA_PARA'), @cc_eq NVARCHAR(MAX), @cc_v NVARCHAR(400), @cc_aem NVARCHAR(MAX), @cc_hal NVARCHAR(MAX);
UPDATE cfg.PARAMETRO SET VALOR = '' WHERE CLIENTE = '486' AND CLAVE = 'CORREO_PRUEBA_PARA';
CREATE TABLE #cc_x (PARA NVARCHAR(MAX), CC NVARCHAR(MAX), CCO NVARCHAR(MAX), ASUNTO NVARCHAR(400), CUERPO_HTML NVARCHAR(MAX), ADJUNTOS NVARCHAR(MAX));
INSERT INTO #cc_x EXEC mail.sp_enviar @plantilla = 'DEVOLUCION_486_AEM', @solo_prueba = 1;
SET @cc_aem = (SELECT TOP (1) CCO FROM mail.ENVIO WHERE PLANTILLA = 'DEVOLUCION_486_AEM' AND ESTATUS = 'PRUEBA' ORDER BY ID DESC);
INSERT INTO #cc_x EXEC mail.sp_enviar @plantilla = 'HALLAZGO_486', @valores = N'{"TIPO":"x","DETALLE":"x","ACCION":"x","PROCESO":"","HTML_TABLA":""}', @solo_prueba = 1;
SET @cc_hal = (SELECT TOP (1) CCO FROM mail.ENVIO WHERE PLANTILLA = 'HALLAZGO_486' AND ESTATUS = 'PRUEBA' ORDER BY ID DESC);
SET @cc_eq = (SELECT PARA FROM mail.v_LISTA_RESUELTA WHERE LISTA = 'ASIGNACIONES_486');
SET @cc_v = CONCAT(
    IIF(@cc_eq IS NULL, 'sin-equipo',
        IIF(NOT EXISTS (SELECT 1 FROM STRING_SPLIT(@cc_eq, ';') s WHERE CHARINDEX(';' + LTRIM(RTRIM(s.value)) + ';', ';' + ISNULL(@cc_aem, '') + ';') = 0), 'aem-con-cco', 'aem-SIN-cco')), '|',
    IIF(ISNULL(@cc_hal, '') = ISNULL((SELECT CCO FROM mail.v_LISTA_RESUELTA WHERE LISTA = 'ASIGNACIONES_486'), ''), 'equipo-igual', 'equipo-DISTINTO'));
UPDATE cfg.PARAMETRO SET VALOR = @cc_redir WHERE CLIENTE = '486' AND CLAVE = 'CORREO_PRUEBA_PARA';
DROP TABLE #cc_x;
EXEC pru.sp_igual N'CORREOS: el equipo de Asignaciones va en copia oculta en los correos a otras listas (no se duplica en los suyos)', N'aem-con-cco|equipo-igual', @cc_v;
GO
/* Bajadas de CYBER configurables (cfg.CYBER_BAJADA): una opcional que falla (ACTFIL sin permiso) solo avisa; una obligatoria detiene */
DECLARE @bj INT = (SELECT MAX(ID_CORRIDA) FROM ops.CORRIDA WHERE CLIENTE = '486' AND PROCESO = 'ASIG' AND ESTATUS = 'OK'), @bje INT, @bjv NVARCHAR(400),
        @bjid BIGINT = (SELECT MAX(ID) FROM ops.BITACORA);
CREATE TABLE #cyber_bajada_prueba (BAJADA VARCHAR(30), ERROR NVARCHAR(400));
INSERT INTO #cyber_bajada_prueba VALUES ('SMS_CORREO', N'ORA-01031: privilegios insuficientes');
EXEC ops.sp_reporte_bajar_cyber @bj;
SET @bjv = CONCAT((SELECT COUNT(*) FROM cfg.CYBER_BAJADA WHERE CLIENTE = '486' AND USO = 'REPORTES' AND ACTIVO = 1), '|',
    (SELECT COUNT(*) FROM ops.BITACORA WHERE ID > @bjid AND ID_CORRIDA = @bj AND PASO = 'REPORTES CYBER' AND ESTATUS = 'AVISO' AND MENSAJE LIKE N'CYBER (SMS_CORREO, opcional): ORA-01031%'), '|',
    (SELECT COUNT(*) FROM ops.BITACORA WHERE ID > @bjid AND ID_CORRIDA = @bj AND PASO = 'REPORTES CYBER' AND MENSAJE LIKE N'De CYBER: GESTION 0 · ESTATUS 0 · ALTA_TELEFONO 0 ·%sin: SMS_CORREO'));
INSERT INTO #cyber_bajada_prueba VALUES ('GESTION', N'ORA-00942: la tabla o vista no existe');
BEGIN TRY EXEC ops.sp_reporte_bajar_cyber @bj; END TRY BEGIN CATCH SET @bje = ERROR_NUMBER(); SET @bjv = CONCAT(@bjv, '|', @bje, '|', IIF(ERROR_MESSAGE() LIKE N'CYBER (GESTION): ORA-00942%', 1, 0)); END CATCH;
DROP TABLE #cyber_bajada_prueba;
EXEC pru.sp_igual N'BAJADAS CYBER: configurables; la opcional (ACTFIL sin permiso) avisa y sigue, la obligatoria detiene', N'4|1|1|50568|1', @bjv;
GO





/* Folios nuevos en el orden de paso.prg: base TDC, CONSUMO, HIPOTECARIO y, dentro de cada una, el renglón del archivo */
DECLARE @fo NVARCHAR(400) = CONCAT(
    IIF((SELECT COUNT(*) FROM stg.LAYOUT_486 WHERE SUB_CTE = 'NVA') > 1, 'hay', 'sin'), '|',
    (SELECT COUNT(*) FROM (SELECT ROW_NUMBER() OVER (ORDER BY ORDEN_ORIGEN) AS R1, ROW_NUMBER() OVER (ORDER BY CAST(FOLIO AS INT)) AS R2
                           FROM stg.LAYOUT_486 WHERE SUB_CTE = 'NVA') x WHERE R1 <> R2), '|',
    (SELECT COUNT(*) FROM stg.LAYOUT_486 WHERE ORDEN_ORIGEN IS NULL OR ORDEN_ORIGEN % 100000000 = 0));
EXEC pru.sp_igual N'FOLIOS: las cuentas nuevas toman folio en el orden del archivo (como paso.prg), no por riesgo', N'hay|0|0', @fo;
GO
/* Base externa para cruces (c:\486.csv): carga, encabezados como columnas de la vista, cruce con el DAT, reemplazo */
DECLARE @cz NVARCHAR(4000), @cze INT;
EXEC ops.sp_cargar_cruce_486 @archivo = N'/datos/cruce/486.csv', @codepage = '';
SET @cz = CONCAT((SELECT COUNT(*) FROM dat.CRUCE_486), '|',
    (SELECT STRING_AGG(CAST(ENCABEZADO AS NVARCHAR(MAX)), N',') WITHIN GROUP (ORDER BY NUM) FROM dat.CRUCE_486_COLUMNA), '|',
    (SELECT C002 FROM dat.CRUCE_486 WHERE C001 = '20000001'), '|');
/* La vista cambia de columnas en cada carga: se consulta con SQL dinámico (si no, el lote no compila) */
DECLARE @czv NVARCHAR(4000);
EXEC sp_executesql N'SET @r = CONCAT((SELECT [NOMBRE] FROM dat.vw_CRUCE_486 WHERE [CREDITO] = ''1000000001''), ''|'',
    (SELECT COUNT(*) FROM dat.vw_CRUCE_486 x JOIN dat.DAT_486 d ON d.RIESGO = x.[CREDITO]))', N'@r NVARCHAR(4000) OUTPUT', @r = @czv OUTPUT;
SET @cz = CONCAT(@cz, @czv, '|', (SELECT COUNT(*) FROM sys.columns WHERE object_id = OBJECT_ID('dat.vw_CRUCE_486')));
EXEC ops.sp_cargar_cruce_486 @archivo = N'/datos/cruce/486_b.csv', @codepage = '';
EXEC sp_executesql N'SET @r = (SELECT CONCAT([CUENTA], '':'', [TRAMO], '':'', LEN([TRAMO])) FROM dat.vw_CRUCE_486)', N'@r NVARCHAR(4000) OUTPUT', @r = @czv OUTPUT;
SET @cz = CONCAT(@cz, '|', (SELECT COUNT(*) FROM dat.CRUCE_486), '|', @czv, '|', (SELECT COUNT(*) FROM dat.CRUCE_486 WHERE C003 IS NOT NULL));
BEGIN TRY EXEC ops.sp_cargar_cruce_486 @archivo = N'/datos/cruce/no_existe.csv', @codepage = ''; END TRY BEGIN CATCH SET @cze = ERROR_NUMBER(); END CATCH;
SET @cz = CONCAT(@cz, '|', @cze, '|', (SELECT COUNT(*) FROM dat.CRUCE_486), '|', (SELECT COUNT(*) FROM dat.CRUCE_486_CARGA));
EXEC pru.sp_igual N'CRUCE: carga c:\486.csv con sus encabezados, se cruza con el DAT y cada carga reemplaza la anterior',
     N'3|CREDITO,NOMBRE,SALDO,NOMBRE_2,C005,FILA_ARCHIVO|LOPEZ|PEREZ, JUAN|2|7|1|1000000001:60-89:5|0|50581|1|2', @cz;
GO
/* Reporte DAT a Operación con el mapeo oficial (ETIQUETADO_ALIAS) */
DECLARE @rmap NVARCHAR(4000) = (SELECT STRING_AGG(CAST(CONCAT(CAMPO, N'=', EXPRESION) AS NVARCHAR(MAX)), N',')
             WITHIN GROUP (ORDER BY CASE CAMPO WHEN 'SEG_CICLO' THEN 1 WHEN 'CLASIFICA' THEN 2 WHEN 'ETIQUETA2' THEN 3 WHEN 'ETIQUETA3' THEN 4
                                               WHEN 'ETIQUETA4' THEN 5 WHEN 'LEYENDA' THEN 6 ELSE 7 END)
      FROM cfg.SALIDA WHERE CLIENTE = '486' AND ARCHIVO = 'DAT_OPERACION'
        AND CAMPO IN ('SEG_CICLO', 'CLASIFICA', 'ETIQUETA2', 'ETIQUETA3', 'ETIQUETA4', 'LEYENDA', 'ETIQUETA10'));
EXEC pru.sp_igual N'REPORTE DAT: SEG_CICLO, ETIQUETA3 y demás según ETIQUETADO_ALIAS',
     N'SEG_CICLO=d.TRAMO,CLASIFICA=d.ESTRA3,ETIQUETA2=d.DES_PROD,ETIQUETA3=d.SEG,ETIQUETA4=d.RIESGO,LEYENDA=d.NOMBRE2,ETIQUETA10=d.ETIQUETA', @rmap;
GO

/* ---------------------------------------------------------------------
   Resultado
   --------------------------------------------------------------------- */
SELECT CASE OK WHEN 1 THEN 'OK   ' ELSE 'FALLA' END AS R, PRUEBA, DETALLE FROM pru.RESULTADO ORDER BY ID;
DECLARE @fallas INT = (SELECT COUNT(*) FROM pru.RESULTADO WHERE OK = 0), @total INT = (SELECT COUNT(*) FROM pru.RESULTADO);
PRINT CONCAT('PRUEBAS: ', @total - @fallas, ' de ', @total, ' OK');
IF @fallas > 0
BEGIN
    SELECT TOP (60) b.ID_CORRIDA, b.PASO, b.ESTATUS, b.REGISTROS, LEFT(b.MENSAJE, 300) AS MENSAJE FROM ops.BITACORA b ORDER BY b.ID;
    THROW 50999, 'Hay pruebas fallidas.', 1;
END;
GO
