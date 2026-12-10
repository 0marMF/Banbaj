USE [BNABAJ_486];   -- base del 486 (si la instalas con otro nombre, cámbialo aquí)
GO
/* =====================================================================
   Banbaj · 05 Tabla fija DAT del cliente 486 (generado por tools/generar_sql_486.py)
   Misma estructura que DAT.DBF (hoja DAT_GENERAL del mapeo) + 3 columnas de control.
   ===================================================================== */
SET NOCOUNT ON;
GO
IF OBJECT_ID('dat.DAT_486') IS NULL
CREATE TABLE dat.DAT_486 (
    FOLIO        VARCHAR(10)    NULL,
    CLIENTE      VARCHAR(3)     NULL,
    SUB_CTE      VARCHAR(10)    NULL,
    NOMBRE1      VARCHAR(50)    NULL,
    NOMBRE2      VARCHAR(20)    NULL,
    RFC          VARCHAR(25)    NULL,
    DIRECC1      VARCHAR(45)    NULL,
    DIRECC2      VARCHAR(40)    NULL,
    DIRECC3      VARCHAR(5)     NULL,
    DIRECC4      VARCHAR(30)    NULL,
    DIRECC5      VARCHAR(6)     NULL,
    GESTOR1      VARCHAR(10)    NULL,
    CUENTA       VARCHAR(20)    NOT NULL,
    TIPO         VARCHAR(25)    NULL,
    TIPO2        VARCHAR(25)    NULL,
    TEL1         VARCHAR(15)    NULL,
    TEL2         VARCHAR(15)    NULL,
    TEL3         VARCHAR(15)    NULL,
    SDO_ACT      DECIMAL(18,2)  NULL,
    CAPITAL      DECIMAL(18,2)  NULL,
    FE_ASIG      DATE           NULL,
    FE_REC       DATE           NULL,
    FE_REG       DATE           NULL,
    CICLO        VARCHAR(10)    NULL,
    PVS          VARCHAR(4)     NULL,
    GESTOR2      VARCHAR(5)     NULL,
    ESTADO       VARCHAR(19)    NULL,
    SUCURSAL     VARCHAR(20)    NULL,
    AREA         VARCHAR(16)    NULL,
    EDO          VARCHAR(4)     NULL,
    CUENTA2      VARCHAR(28)    NULL,
    RIESGO       VARCHAR(35)    NOT NULL,
    DES_PROD     VARCHAR(40)    NULL,
    STATUS       VARCHAR(6)     NULL,
    SALDO1       DECIMAL(18,2)  NULL,
    SALDO2       DECIMAL(18,2)  NULL,
    SALDO3       DECIMAL(18,2)  NULL,
    MAIL         VARCHAR(45)    NULL,
    SEGMENTO     VARCHAR(30)    NULL,
    PAG_MIN      DECIMAL(18,2)  NULL,
    SDO_VDO      DECIMAL(18,2)  NULL,
    BUCKET       VARCHAR(30)    NULL,
    TRAMO        VARCHAR(20)    NULL,
    TRABAJO      VARCHAR(30)    NULL,
    MODALLIDAD   VARCHAR(30)    NULL,
    SEG          VARCHAR(15)    NULL,
    CUENTA3      VARCHAR(20)    NULL,
    ESTRA4       VARCHAR(15)    NULL,
    ESTRA3       VARCHAR(15)    NULL,
    TEL4         VARCHAR(15)    NULL,
    TEL5         VARCHAR(15)    NULL,
    TEL6         VARCHAR(15)    NULL,
    TEL7         VARCHAR(15)    NULL,
    TEL8         VARCHAR(15)    NULL,
    TEL9         VARCHAR(15)    NULL,
    TEL10        VARCHAR(15)    NULL,
    TEL11        VARCHAR(15)    NULL,
    TEL12        VARCHAR(15)    NULL,
    TEL13        VARCHAR(15)    NULL,
    TEL14        VARCHAR(15)    NULL,
    TEL15        VARCHAR(15)    NULL,
    TEL16        VARCHAR(15)    NULL,
    SEGMENTO2    VARCHAR(20)    NULL,
    GARAN        VARCHAR(15)    NULL,
    REE          VARCHAR(15)    NULL,
    ETIQUETA     VARCHAR(15)    NULL,
    ETIQUETA5    VARCHAR(20)    NULL,
    ETIQUETA1    VARCHAR(10)    NULL,
    CORREO1      VARCHAR(100)   NULL,
    CORREO2      VARCHAR(100)   NULL,
    ID_CORRIDA_ALTA INT          NULL,
    ID_CORRIDA_ULT  INT          NULL,
    FE_ULT_ACT      DATETIME2(0) NULL,
    ETIQUETA6       VARCHAR(15)  NULL,
    CTA_BANCO       VARCHAR(20)  NULL,
    CONSTRAINT PK_DAT_486 PRIMARY KEY (RIESGO)
);
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'UX_DAT_486_CUENTA2')
    CREATE UNIQUE INDEX UX_DAT_486_CUENTA2 ON dat.DAT_486 (CUENTA2) WHERE CUENTA2 IS NOT NULL;
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_DAT_486_DES_PROD')
    CREATE INDEX IX_DAT_486_DES_PROD ON dat.DAT_486 (DES_PROD);
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_DAT_486_RIESGO')
    CREATE INDEX IX_DAT_486_RIESGO ON dat.DAT_486 (RIESGO, SEGMENTO2);
GO
/* Copia del DAT por corrida (retroceso). Misma estructura + ID_CORRIDA_RESPALDO. */
IF OBJECT_ID('ops.RESPALDO_DAT_486') IS NULL
BEGIN
    SELECT TOP (0) CAST(0 AS INT) AS ID_CORRIDA_RESPALDO, * INTO ops.RESPALDO_DAT_486 FROM dat.DAT_486;
    CREATE CLUSTERED INDEX CX_RESPALDO_DAT_486 ON ops.RESPALDO_DAT_486 (ID_CORRIDA_RESPALDO);
END;
GO
/* ETIQUETA6 (REE por la base maestra). Al final en el DAT y en el respaldo,
   que se copian con SELECT * */
IF COL_LENGTH('dat.DAT_486', 'ETIQUETA6') IS NULL ALTER TABLE dat.DAT_486 ADD ETIQUETA6 VARCHAR(15) NULL;
IF COL_LENGTH('ops.RESPALDO_DAT_486', 'ETIQUETA6') IS NULL ALTER TABLE ops.RESPALDO_DAT_486 ADD ETIQUETA6 VARCHAR(15) NULL;
GO
/* CTA_BANCO es la cuenta del banco que va a CYBER (DMSSNUM del SCBSDOS, listas de etiquetas): en TDC la armada
   (últimos 4 dígitos de PRIME+4DIG + RFC), en Consumo e Hipotecario el crédito. */
IF COL_LENGTH('dat.DAT_486', 'CTA_BANCO') IS NULL ALTER TABLE dat.DAT_486 ADD CTA_BANCO VARCHAR(20) NULL;
IF COL_LENGTH('ops.RESPALDO_DAT_486', 'CTA_BANCO') IS NULL ALTER TABLE ops.RESPALDO_DAT_486 ADD CTA_BANCO VARCHAR(20) NULL;
GO
/* Llave única = RIESGO (diciembre 2026). CUENTA muestra la cuenta creada (en TDC la armada; en Consumo e Hipotecario
   el crédito) y ya no es llave. Servidores con la llave anterior (PK sobre CUENTA, que guardaba el riesgo):
     1. RIESGO = CUENTA (la llave de siempre: mismos valores que usan el histórico y las devoluciones)
     2. CUENTA = CTA_BANCO (la cuenta creada)
     3. la llave primaria pasa a RIESGO
   Las corridas de antes ya no se pueden revertir (sus respaldos traen la llave anterior): LLAVE_RIESGO_MIGRADA. */
IF EXISTS (SELECT 1 FROM sys.indexes i JOIN sys.index_columns ic ON ic.object_id = i.object_id AND ic.index_id = i.index_id
           JOIN sys.columns c ON c.object_id = ic.object_id AND c.column_id = ic.column_id
           WHERE i.object_id = OBJECT_ID('dat.DAT_486') AND i.is_primary_key = 1 AND c.name = 'CUENTA')
BEGIN
    SET XACT_ABORT ON;
    BEGIN TRANSACTION;
    UPDATE dat.DAT_486 SET RIESGO = CUENTA WHERE ISNULL(RIESGO, '') <> CUENTA;
    UPDATE dat.DAT_486 SET CUENTA = LEFT(CTA_BANCO, 20) WHERE NULLIF(LTRIM(RTRIM(CTA_BANCO)), '') IS NOT NULL AND CTA_BANCO <> CUENTA;
    IF EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_DAT_486_RIESGO' AND object_id = OBJECT_ID('dat.DAT_486'))
        DROP INDEX IX_DAT_486_RIESGO ON dat.DAT_486;
    ALTER TABLE dat.DAT_486 DROP CONSTRAINT PK_DAT_486;
    ALTER TABLE dat.DAT_486 ALTER COLUMN RIESGO VARCHAR(35) NOT NULL;
    ALTER TABLE dat.DAT_486 ADD CONSTRAINT PK_DAT_486 PRIMARY KEY (RIESGO);
    DECLARE @ult INT = ISNULL((SELECT MAX(ID_CORRIDA) FROM ops.CORRIDA WHERE CLIENTE = '486'), 0);
    IF @ult > 0 AND OBJECT_ID('cfg.PARAMETRO') IS NOT NULL
    BEGIN
        IF EXISTS (SELECT 1 FROM cfg.PARAMETRO WHERE CLIENTE = '486' AND CLAVE = 'LLAVE_RIESGO_MIGRADA')
            UPDATE cfg.PARAMETRO SET VALOR = CAST(@ult AS VARCHAR(20)) WHERE CLIENTE = '486' AND CLAVE = 'LLAVE_RIESGO_MIGRADA'
              AND ISNULL(TRY_CONVERT(INT, VALOR), 0) < @ult;
        ELSE
            INSERT INTO cfg.PARAMETRO (CLIENTE, CLAVE, VALOR, DESCRIPCION)
            VALUES ('486', 'LLAVE_RIESGO_MIGRADA', CAST(@ult AS VARCHAR(20)),
                    N'Última corrida antes del último cambio de llave: esa y las anteriores ya no se pueden revertir');
    END;
    COMMIT TRANSACTION;
    PRINT CONCAT('DAT: la llave única pasó a RIESGO y CUENTA muestra la cuenta creada. Corridas hasta la ', @ult, ' ya no se pueden revertir.');
END;
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_DAT_486_RIESGO' AND object_id = OBJECT_ID('dat.DAT_486'))
    CREATE INDEX IX_DAT_486_RIESGO ON dat.DAT_486 (RIESGO, SEGMENTO2);
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_DAT_486_CUENTA' AND object_id = OBJECT_ID('dat.DAT_486'))
    CREATE INDEX IX_DAT_486_CUENTA ON dat.DAT_486 (CUENTA);
GO
