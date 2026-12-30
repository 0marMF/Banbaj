USE [BNABAJ_486];   -- base del 486 (si la instalas con otro nombre, cámbialo aquí)
GO
/* =====================================================================
   Banbaj · 01 Esquemas y tablas base
   ---------------------------------------------------------------------
   Esquemas:
     dat  -> tablas FIJAS del negocio (DAT por cliente e histórico de folios)
     cfg  -> catálogos editables (archivos, columnas, homologación, reglas,
             salidas, etiquetas, exclusiones, parámetros)
     stg  -> tablas de trabajo que se recrean en cada corrida
     ops  -> operación: corridas, bitácora, rechazos, devoluciones, salidas
     mail -> listas de distribución y plantillas de correo
   Requiere SQL Server 2017 o superior (STRING_AGG, BULK INSERT FORMAT='CSV').
   Ejecutar en la base de datos destino (ej. USE BD_EXT;).
   ===================================================================== */
SET NOCOUNT ON;
GO
IF SCHEMA_ID('dat')  IS NULL EXEC('CREATE SCHEMA dat');
IF SCHEMA_ID('cfg')  IS NULL EXEC('CREATE SCHEMA cfg');
IF SCHEMA_ID('stg')  IS NULL EXEC('CREATE SCHEMA stg');
IF SCHEMA_ID('ops')  IS NULL EXEC('CREATE SCHEMA ops');
IF SCHEMA_ID('mail') IS NULL EXEC('CREATE SCHEMA mail');
GO

/* ---------------------------------------------------------------------
   HISTÓRICO DE FOLIOS (tabla fija)
   Sustituye a tab7 (consecutivo), historia (altas) y PURGA/DEVOL (bajas).
   --------------------------------------------------------------------- */
IF OBJECT_ID('dat.FOLIO_CONSECUTIVO') IS NULL
CREATE TABLE dat.FOLIO_CONSECUTIVO (
    CLIENTE       VARCHAR(10)  NOT NULL CONSTRAINT PK_FOLIO_CONSECUTIVO PRIMARY KEY,
    ULTIMO_FOLIO  INT          NOT NULL,
    FE_ACT        DATETIME2(0) NOT NULL CONSTRAINT DF_FOLIO_CONSECUTIVO_FE DEFAULT SYSDATETIME()
);
GO
IF OBJECT_ID('dat.HISTORIA_FOLIO') IS NULL
CREATE TABLE dat.HISTORIA_FOLIO (
    ID            BIGINT IDENTITY(1,1) NOT NULL CONSTRAINT PK_HISTORIA_FOLIO PRIMARY KEY,
    CLIENTE       VARCHAR(10)   NOT NULL,
    CUENTA        VARCHAR(20)   NOT NULL,            -- llave única: el riesgo (DAT.RIESGO)
    FOLIO         INT           NOT NULL,
    CUENTA2       VARCHAR(28)   NOT NULL,            -- cuenta en CYBER ('486-'+FOLIO)
    SEGMENTO2     VARCHAR(20)   NULL,
    RIESGO        VARCHAR(35)   NULL,                -- crédito con el que llegan los pagos (DAT.RIESGO)
    SUB_CTE       VARCHAR(3)    NOT NULL,            -- NVA / REA
    ESTATUS       CHAR(1)       NOT NULL CONSTRAINT DF_HISTORIA_FOLIO_EST DEFAULT 'A',  -- A=activa, B=baja
    FE_ALTA       DATE          NULL,                -- vacía en los periodos migrados de historia.dbf
    FE_BAJA       DATE          NULL,
    MOTIVO_BAJA   VARCHAR(60)   NULL,
    ID_CORRIDA_ALTA INT         NULL,
    ID_CORRIDA_BAJA INT         NULL,
    DATOS_BAJA    NVARCHAR(MAX) NULL,                -- foto JSON del registro del DAT al darse de baja
    CONSTRAINT CK_HISTORIA_FOLIO_EST CHECK (ESTATUS IN ('A','B')),
    CONSTRAINT CK_HISTORIA_FOLIO_SUB CHECK (SUB_CTE IN ('NVA','REA'))
);
GO
/* Bases creadas antes: FE_ALTA pasa a aceptar vacío (el índice se vuelve a crear abajo) */
IF EXISTS (SELECT 1 FROM sys.columns WHERE object_id = OBJECT_ID('dat.HISTORIA_FOLIO') AND name = 'FE_ALTA' AND is_nullable = 0)
BEGIN
    IF EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_HISTORIA_FOLIO_CUENTA' AND object_id = OBJECT_ID('dat.HISTORIA_FOLIO'))
        DROP INDEX IX_HISTORIA_FOLIO_CUENTA ON dat.HISTORIA_FOLIO;
    ALTER TABLE dat.HISTORIA_FOLIO ALTER COLUMN FE_ALTA DATE NULL;
END;
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_HISTORIA_FOLIO_CUENTA')
    CREATE INDEX IX_HISTORIA_FOLIO_CUENTA ON dat.HISTORIA_FOLIO (CLIENTE, CUENTA, FE_ALTA DESC) INCLUDE (FOLIO, ESTATUS);
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'UX_HISTORIA_FOLIO_FOLIO_ACTIVO')
    CREATE UNIQUE INDEX UX_HISTORIA_FOLIO_FOLIO_ACTIVO ON dat.HISTORIA_FOLIO (CLIENTE, FOLIO) WHERE ESTATUS = 'A';
GO

/* ---------------------------------------------------------------------
   OPERACIÓN
   --------------------------------------------------------------------- */
IF OBJECT_ID('ops.CORRIDA') IS NULL
CREATE TABLE ops.CORRIDA (
    ID_CORRIDA     INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_CORRIDA PRIMARY KEY,
    CLIENTE        VARCHAR(10)   NOT NULL,
    PROCESO        VARCHAR(10)   NOT NULL,           -- ASIG / ACT / RET (retiro por solicitud) / ETI (etiquetado manual)
    FECHA_PROCESO  DATE          NOT NULL,
    HORA_LLEGADA   TIME(0)       NULL,               -- hora en que llegó la información del banco
    INICIO         DATETIME2(0)  NOT NULL CONSTRAINT DF_CORRIDA_INICIO DEFAULT SYSDATETIME(),
    FIN            DATETIME2(0)  NULL,
    ESTATUS        VARCHAR(15)   NOT NULL CONSTRAINT DF_CORRIDA_ESTATUS DEFAULT 'EN_PROCESO',
    USUARIO        SYSNAME       NOT NULL CONSTRAINT DF_CORRIDA_USUARIO DEFAULT ORIGINAL_LOGIN(),
    MENSAJE        NVARCHAR(4000) NULL,
    CONSTRAINT CK_CORRIDA_PROCESO CHECK (PROCESO IN ('ASIG','ACT','RET','ETI','PRUEBA')),
    CONSTRAINT CK_CORRIDA_ESTATUS CHECK (ESTATUS IN ('EN_PROCESO','OK','ERROR','CANCELADA','REVERTIDA')),
    REVERTIDA_AUTO BIT          NOT NULL CONSTRAINT DF_CORRIDA_REV_AUTO DEFAULT 0   -- 1 = falló y se revirtió sola (conserva ERROR / CANCELADA)
);
GO
IF COL_LENGTH('ops.CORRIDA', 'REVERTIDA_AUTO') IS NULL
    ALTER TABLE ops.CORRIDA ADD REVERTIDA_AUTO BIT NOT NULL CONSTRAINT DF_CORRIDA_REV_AUTO DEFAULT 0;
GO
/* Corrida "en silencio" (sp_asignacion_486 / sp_actualizacion_486 con @sin_correos / @sin_cyber):
   SIN_CORREOS = no salen los correos a Operación y AEM (parámetro CORREO_LISTAS_SILENCIO); los de Asignaciones sí.
   SIN_CYBER   = no se ejecuta nada en CYBER (scripts, arribo automático); los archivos se escriben completos. */
IF COL_LENGTH('ops.CORRIDA', 'SIN_CORREOS') IS NULL
    ALTER TABLE ops.CORRIDA ADD SIN_CORREOS BIT NOT NULL CONSTRAINT DF_CORRIDA_SIN_CORREOS DEFAULT 0;
IF COL_LENGTH('ops.CORRIDA', 'SIN_CYBER') IS NULL
    ALTER TABLE ops.CORRIDA ADD SIN_CYBER BIT NOT NULL CONSTRAINT DF_CORRIDA_SIN_CYBER DEFAULT 0;
GO
/* Bases creadas antes: se agregan 'RET', 'ETI' y 'PRUEBA' (prueba de lectura de archivos, no toca el DAT) al check */
IF EXISTS (SELECT 1 FROM sys.check_constraints WHERE name = 'CK_CORRIDA_PROCESO' AND definition NOT LIKE '%PRUEBA%')
BEGIN
    ALTER TABLE ops.CORRIDA DROP CONSTRAINT CK_CORRIDA_PROCESO;
    ALTER TABLE ops.CORRIDA ADD CONSTRAINT CK_CORRIDA_PROCESO CHECK (PROCESO IN ('ASIG','ACT','RET','ETI','PRUEBA'));
END;
GO
IF OBJECT_ID('ops.BITACORA') IS NULL
CREATE TABLE ops.BITACORA (
    ID          BIGINT IDENTITY(1,1) NOT NULL CONSTRAINT PK_BITACORA PRIMARY KEY,
    ID_CORRIDA  INT            NOT NULL,
    FECHA       DATETIME2(0)   NOT NULL CONSTRAINT DF_BITACORA_FECHA DEFAULT SYSDATETIME(),
    PASO        VARCHAR(80)    NOT NULL,
    ESTATUS     VARCHAR(15)    NOT NULL,             -- INICIO / OK / AVISO / ERROR
    REGISTROS   INT            NULL,
    MENSAJE     NVARCHAR(4000) NULL
);
GO
/* Cómo se ejecutó y quién (diciembre 2026): ORIGEN = JOB (pasos del job de SQL Server Agent) o MANUAL; USUARIO = el
   login real de la sesión (ORIGINAL_LOGIN: aunque un procedimiento cambie de contexto, queda quien lo corrió).
   Los pasos del job marcan la sesión con sp_set_session_context 'BANBAJ_ORIGEN' = 'JOB'; si no, se reconoce el Agente
   por el nombre de la aplicación. */
IF COL_LENGTH('ops.CORRIDA', 'ORIGEN') IS NULL
    ALTER TABLE ops.CORRIDA ADD ORIGEN VARCHAR(10) NOT NULL CONSTRAINT DF_CORRIDA_ORIGEN
        DEFAULT (CASE WHEN CAST(SESSION_CONTEXT(N'BANBAJ_ORIGEN') AS VARCHAR(10)) = 'JOB' OR APP_NAME() LIKE 'SQLAgent%' THEN 'JOB' ELSE 'MANUAL' END);
IF COL_LENGTH('ops.BITACORA', 'ORIGEN') IS NULL
    ALTER TABLE ops.BITACORA ADD ORIGEN VARCHAR(10) NOT NULL CONSTRAINT DF_BITACORA_ORIGEN
        DEFAULT (CASE WHEN CAST(SESSION_CONTEXT(N'BANBAJ_ORIGEN') AS VARCHAR(10)) = 'JOB' OR APP_NAME() LIKE 'SQLAgent%' THEN 'JOB' ELSE 'MANUAL' END);
IF COL_LENGTH('ops.BITACORA', 'USUARIO') IS NULL
    ALTER TABLE ops.BITACORA ADD USUARIO NVARCHAR(128) NOT NULL CONSTRAINT DF_BITACORA_USUARIO DEFAULT (ORIGINAL_LOGIN());
GO
IF EXISTS (SELECT 1 FROM sys.default_constraints WHERE name = 'DF_CORRIDA_USUARIO' AND definition NOT LIKE '%original_login%')
BEGIN
    ALTER TABLE ops.CORRIDA DROP CONSTRAINT DF_CORRIDA_USUARIO;
    ALTER TABLE ops.CORRIDA ADD CONSTRAINT DF_CORRIDA_USUARIO DEFAULT (ORIGINAL_LOGIN()) FOR USUARIO;
END;
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_BITACORA_CORRIDA')
    CREATE INDEX IX_BITACORA_CORRIDA ON ops.BITACORA (ID_CORRIDA, ID);
GO
IF OBJECT_ID('ops.ARCHIVO_CARGADO') IS NULL
CREATE TABLE ops.ARCHIVO_CARGADO (
    ID_CORRIDA   INT           NOT NULL,
    ID_ARCHIVO   INT           NOT NULL,
    RUTA         NVARCHAR(500) NULL,
    LEIDOS       INT           NULL,
    INSERTADOS   INT           NULL,
    RECHAZADOS   INT           NULL,
    ESTATUS      VARCHAR(15)   NOT NULL,             -- CARGADO / NO_RECIBIDO / ERROR
    FECHA        DATETIME2(0)  NOT NULL CONSTRAINT DF_ARCHIVO_CARGADO_FECHA DEFAULT SYSDATETIME(),
    CONSTRAINT PK_ARCHIVO_CARGADO PRIMARY KEY (ID_CORRIDA, ID_ARCHIVO)
);
GO
IF OBJECT_ID('ops.RECHAZO') IS NULL
CREATE TABLE ops.RECHAZO (
    ID          BIGINT IDENTITY(1,1) NOT NULL CONSTRAINT PK_RECHAZO PRIMARY KEY,
    ID_CORRIDA  INT            NOT NULL,
    ORIGEN      VARCHAR(100)   NOT NULL,             -- código de archivo o de regla
    FILA        INT            NULL,
    MOTIVO      NVARCHAR(1000) NOT NULL,
    DATOS       NVARCHAR(MAX)  NULL,                 -- registro en JSON
    FECHA       DATETIME2(0)   NOT NULL CONSTRAINT DF_RECHAZO_FECHA DEFAULT SYSDATETIME()
);
GO
IF OBJECT_ID('ops.DEVOLUCION') IS NULL
CREATE TABLE ops.DEVOLUCION (
    ID_CORRIDA  INT          NOT NULL,
    CLIENTE     VARCHAR(10)  NOT NULL,
    CUENTA      VARCHAR(20)  NOT NULL,
    SEGMENTO2   VARCHAR(20)  NULL,
    MOTIVO      VARCHAR(100) NOT NULL,
    ORIGEN      VARCHAR(100) NOT NULL,
    PROCESADA   BIT          NOT NULL CONSTRAINT DF_DEVOLUCION_PROC DEFAULT 0,
    FECHA       DATETIME2(0) NOT NULL CONSTRAINT DF_DEVOLUCION_FECHA DEFAULT SYSDATETIME(),
    CONSTRAINT PK_DEVOLUCION PRIMARY KEY (ID_CORRIDA, CUENTA)
);
GO
IF OBJECT_ID('ops.SALIDA_LINEA') IS NULL
CREATE TABLE ops.SALIDA_LINEA (
    ID_CORRIDA  INT            NOT NULL,
    ARCHIVO     VARCHAR(50)    NOT NULL,
    NUM         INT            NOT NULL,
    LINEA       NVARCHAR(4000) NOT NULL,
    CONSTRAINT PK_SALIDA_LINEA PRIMARY KEY (ID_CORRIDA, ARCHIVO, NUM)
);
GO
/* Sentencias para CYBER (Oracle). Se generan aquí y se ejecutan con sqlplus
   o por linked server cuando el operador autoriza el arribo. */
IF OBJECT_ID('ops.CYBER_SCRIPT') IS NULL
CREATE TABLE ops.CYBER_SCRIPT (
    ID_CORRIDA  INT            NOT NULL,
    SCRIPT      VARCHAR(50)    NOT NULL,             -- ACT_SALDOS / ACT_VENCIDO / ACT_PAGMIN / RETIRO ...
    NUM         INT            NOT NULL,
    SENTENCIA   NVARCHAR(4000) NOT NULL,
    CONSTRAINT PK_CYBER_SCRIPT PRIMARY KEY (ID_CORRIDA, SCRIPT, NUM)
);
GO
/* Respaldo por corrida para el retroceso (ops.sp_revertir_corrida).
   La copia del DAT va en ops.RESPALDO_DAT_486 (se crea junto con el DAT). */
IF OBJECT_ID('ops.RESPALDO_CONTROL') IS NULL
CREATE TABLE ops.RESPALDO_CONTROL (
    ID_CORRIDA    INT          NOT NULL CONSTRAINT PK_RESPALDO_CONTROL PRIMARY KEY,
    CLIENTE       VARCHAR(10)  NOT NULL,
    ULTIMO_FOLIO  INT          NULL,
    REGISTROS     INT          NOT NULL,
    FECHA         DATETIME2(0) NOT NULL CONSTRAINT DF_RESPALDO_CONTROL_FECHA DEFAULT SYSDATETIME()
);
GO
/* Pagos arribados (antes PAGTOT.DBF). Tabla fija: de PAGTOT solo importan los campos
   con los que se valida que un pago no se arribe dos veces (pagos.prg):
   CUENTA + FE_PAG + importe. IDE '500', GRUPO '1', SEGMENTO 'pbank', AGEN 'SERTEC'
   y TRAN 'PAGO' son constantes del layout SCBPAG y no se guardan; MOREAL repite MONT.
   ID_CORRIDA = 0 y ORIGEN = 'PAGTOT' para lo migrado. */
IF OBJECT_ID('dat.PAGO_ARRIBADO') IS NULL
CREATE TABLE dat.PAGO_ARRIBADO (
    ID          BIGINT IDENTITY(1,1) NOT NULL CONSTRAINT PK_PAGO_ARRIBADO PRIMARY KEY,
    CLIENTE     VARCHAR(10)    NOT NULL,
    CUENTA      VARCHAR(25)    NOT NULL,              -- cuenta del banco (llave para no repetir pagos)
    CUENTA2     VARCHAR(28)    NULL,                  -- 486-folio: va en el SCBPAG y cuadra contra lo que baja de CYBER
    FE_PAG      DATE           NOT NULL,
    IMPORTE     DECIMAL(15,2)  NOT NULL,
    FE_REG      DATE           NULL,                  -- día en que se arribó
    ID_CORRIDA  INT            NOT NULL,
    ORIGEN      VARCHAR(10)    NOT NULL CONSTRAINT DF_PAGO_ARRIBADO_ORIGEN DEFAULT 'CORRIDA'   -- CORRIDA / PAGTOT
);
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_PAGO_ARRIBADO_LLAVE')
    CREATE INDEX IX_PAGO_ARRIBADO_LLAVE ON dat.PAGO_ARRIBADO (CLIENTE, CUENTA, FE_PAG, IMPORTE);
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_PAGO_ARRIBADO_CORRIDA')
    CREATE INDEX IX_PAGO_ARRIBADO_CORRIDA ON dat.PAGO_ARRIBADO (ID_CORRIDA);
GO
/* Teléfonos que se arriban a CYBER en la asignación (antes TELSAN.DBF): uno por
   cuenta + área + teléfono. CYBER (RCVRY.JSP_TEL_REMESA_486_BANBAJ) purga y agrega. */
IF OBJECT_ID('ops.TELEFONO') IS NULL
CREATE TABLE ops.TELEFONO (
    ID_CORRIDA  INT          NOT NULL,
    CUENTA2     VARCHAR(28)  NOT NULL,
    AREA        VARCHAR(5)   NOT NULL,
    TELEFONO    VARCHAR(13)  NOT NULL,
    TIPOTEL     CHAR(1)      NOT NULL,                -- 1 = TEL1, 2 = TEL2, 4 = otro fijo, 5 = celular
    CAMPO_DAT   VARCHAR(10)  NOT NULL,                -- TEL1..TEL16 de donde salió
    CONSTRAINT PK_TELEFONO PRIMARY KEY (ID_CORRIDA, CUENTA2, AREA, TELEFONO)
);
GO
/* Teléfonos erróneos del DAT que no suben a CYBER (formato, plan de numeración o lada que no admite CYBER).
   Uno por cuenta y teléfono, la primera vez que se ve. GESCAR = 1: salió en el gescar de teléfono erróneo de esa
   corrida (SCBACTH_TELERR.TXT); 0 = ya estaba cuando se encendió el gescar (primera corrida), no se avisa. */
IF OBJECT_ID('ops.TELEFONO_ERRONEO') IS NULL
CREATE TABLE ops.TELEFONO_ERRONEO (
    ID          INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_TELEFONO_ERRONEO PRIMARY KEY,
    CLIENTE     VARCHAR(10)   NOT NULL,
    CUENTA2     VARCHAR(28)   NOT NULL,
    TELEFONO    VARCHAR(40)   NOT NULL,             -- como quedó limpio (sin espacios, guiones…; últimos 10)
    CAMPO_DAT   VARCHAR(10)   NOT NULL,             -- TEL1..TEL16
    MOTIVO      VARCHAR(30)   NOT NULL,             -- FORMATO / SIN PLAN DE NUMERACION / LADA NO VALIDA
    ID_CORRIDA  INT           NOT NULL,             -- asignación en que se vio por primera vez
    GESCAR      BIT           NOT NULL,
    SECU        INT           NOT NULL CONSTRAINT DF_TELEFONO_ERRONEO_SECU DEFAULT 0,
    FE_ALTA     DATETIME2(0)  NOT NULL CONSTRAINT DF_TELEFONO_ERRONEO_FE DEFAULT SYSDATETIME(),
    CONSTRAINT UQ_TELEFONO_ERRONEO UNIQUE (CLIENTE, CUENTA2, TELEFONO)
);
GO
/* NUEVO lo marca la depuración de teléfonos (TEL_DEPURACION = DIFERENCIA): 1 = no existe en PHONE, va en el SCBTEL.
   NULL = aún no se depura (el SCBTEL lleva todos) */
IF COL_LENGTH('ops.TELEFONO', 'NUEVO') IS NULL
    ALTER TABLE ops.TELEFONO ADD NUEVO BIT NULL;
GO
/* stg.CYBER_TEL_NUEVOS ya no se usa: se borra en servidores que la tengan */
DROP TABLE IF EXISTS stg.CYBER_TEL_NUEVOS;
GO
/* Depuración de teléfonos por diferencia: foto de PHONE de las cuentas activas del 486 (activos e inactivos)
   y lo que sale de compararla con nuestros teléfonos. Solo ops.TEL_DEPURA sube a CYBER (RCVRY.JSP_TAB_TEL_DEPURA_486):
     I = activo en CYBER que no está en nuestro archivo (se inactiva, HIAS)
     A = inactivo en CYBER que sí está (se activa, HAAS)
     N = nuestro y no existe en PHONE (nuevo: va en el SCBTEL)
   Los teléfonos de gestores de queja (TEL_GESTORES_QUEJA) no se tocan. */
IF OBJECT_ID('stg.CYBER_PHONE_FOTO') IS NULL
CREATE TABLE stg.CYBER_PHONE_FOTO (CUENTA NVARCHAR(28) NULL, AREA NVARCHAR(10) NULL, TELEFONO NVARCHAR(20) NULL,
                                   ESTATUS NVARCHAR(5) NULL, GESTOR NVARCHAR(20) NULL);
GO
/* Reportes a Operación (DAT, teléfonos y correos): lo que solo tiene CYBER, bajado al momento de generarlos
   (ops.sp_reportes_operacion). Gestión de RCVRY.RPT_DAT_486_1, último SMS y correo de RCVRY.ACTFIL, fecha de alta de PHONE. */
IF OBJECT_ID('stg.CYBER_RPT_DAT') IS NULL
CREATE TABLE stg.CYBER_RPT_DAT (
    CUENTA NVARCHAR(400) NULL, GRUPO NVARCHAR(400) NULL, ESTATUS NVARCHAR(400) NULL, FE_ULT_SR NVARCHAR(400) NULL, ULT_CA_SR NVARCHAR(400) NULL,
    ULT_CR_SR NVARCHAR(400) NULL, ABAN_SR NVARCHAR(400) NULL, FE_ULT_CR NVARCHAR(400) NULL, ABAN_CR NVARCHAR(400) NULL,
    TEL1 NVARCHAR(400) NULL, TEL2 NVARCHAR(400) NULL, TEL3 NVARCHAR(400) NULL, FE_PP NVARCHAR(400) NULL,
    ULT_VISITA NVARCHAR(400) NULL, ULT_CARTA NVARCHAR(400) NULL, ULT_SMS NVARCHAR(400) NULL, ULT_DISCA NVARCHAR(400) NULL, ULT_MAIL NVARCHAR(400) NULL,
    SEG_CICLO NVARCHAR(400) NULL, CLASIFICA NVARCHAR(400) NULL, SUB_PRO NVARCHAR(400) NULL, ULT_HERRA NVARCHAR(400) NULL,
    CONT_VISITA NVARCHAR(400) NULL, CONT_CARTA NVARCHAR(400) NULL, CONT_SMS NVARCHAR(400) NULL, CONT_DIS NVARCHAR(400) NULL, CONT_MAIL NVARCHAR(400) NULL,
    ETIQUETA_5 NVARCHAR(400) NULL, CTN_LS NVARCHAR(400) NULL, CTN_LE NVARCHAR(400) NULL, ETIQUETA10 NVARCHAR(400) NULL);
GO
IF OBJECT_ID('stg.CYBER_ACTFIL_REP') IS NULL
CREATE TABLE stg.CYBER_ACTFIL_REP (CUENTA NVARCHAR(400) NULL, FE_SMS NVARCHAR(400) NULL, FE_EMAIL NVARCHAR(400) NULL);
GO
/* De qué tabla de CYBER y con qué consulta se baja lo que no tenemos (reportes a Operación). Lo llena 56_sp_reportes_operacion.sql
   solo si no existe; para cambiar de tabla basta un UPDATE de CONSULTA. */
IF OBJECT_ID('cfg.CYBER_BAJADA') IS NULL
CREATE TABLE cfg.CYBER_BAJADA (
    CLIENTE     VARCHAR(10)    NOT NULL,
    BAJADA      VARCHAR(30)    NOT NULL,
    USO         VARCHAR(20)    NOT NULL CONSTRAINT DF_CYBER_BAJADA_USO DEFAULT 'REPORTES',
    ORDEN       INT            NOT NULL CONSTRAINT DF_CYBER_BAJADA_ORDEN DEFAULT 10,
    DESTINO     NVARCHAR(128)  NOT NULL,
    CONSULTA    NVARCHAR(MAX)  NOT NULL,
    OBLIGATORIA BIT            NOT NULL CONSTRAINT DF_CYBER_BAJADA_OBLIG DEFAULT 1,
    ACTIVO      BIT            NOT NULL CONSTRAINT DF_CYBER_BAJADA_ACTIVO DEFAULT 1,
    DESCRIPCION NVARCHAR(400)  NULL,
    CONSTRAINT PK_CYBER_BAJADA PRIMARY KEY (CLIENTE, BAJADA));
GO
IF OBJECT_ID('stg.CYBER_ESTATUS_REP') IS NULL
CREATE TABLE stg.CYBER_ESTATUS_REP (CUENTA NVARCHAR(400) NULL, ESTATUS NVARCHAR(400) NULL);
GO
IF OBJECT_ID('stg.CYBER_PHONE_ALTA') IS NULL
CREATE TABLE stg.CYBER_PHONE_ALTA (CUENTA NVARCHAR(400) NULL, AREA NVARCHAR(400) NULL, TELEFONO NVARCHAR(400) NULL, FE_ALTA NVARCHAR(400) NULL);
GO
/* Lo que viene de CYBER puede ser más largo de lo esperado (fallaba con "String or binary data would be truncated"): todo a NVARCHAR(400) */
DECLARE @alt NVARCHAR(MAX) = N'';
SELECT @alt += N'ALTER TABLE ' + QUOTENAME(SCHEMA_NAME(t.schema_id)) + N'.' + QUOTENAME(t.name) + N' ALTER COLUMN ' + QUOTENAME(c.name) + N' NVARCHAR(400) NULL;' + NCHAR(10)
FROM sys.columns c JOIN sys.tables t ON t.object_id = c.object_id
WHERE SCHEMA_NAME(t.schema_id) = N'stg' AND t.name IN (N'CYBER_RPT_DAT', N'CYBER_ACTFIL_REP', N'CYBER_PHONE_ALTA', N'CYBER_ESTATUS_REP') AND c.max_length BETWEEN 1 AND 799;
IF @alt <> N'' EXEC (@alt);
GO
IF OBJECT_ID('ops.TEL_DEPURA') IS NULL
CREATE TABLE ops.TEL_DEPURA (
    ID_CORRIDA  INT          NOT NULL,
    CUENTA2     VARCHAR(28)  NOT NULL,
    AREA        VARCHAR(10)  NOT NULL,
    TELEFONO    VARCHAR(20)  NOT NULL,
    ACCION      CHAR(1)      NOT NULL CONSTRAINT CK_TEL_DEPURA_ACCION CHECK (ACCION IN ('I', 'A', 'N')),
    CONSTRAINT PK_TEL_DEPURA PRIMARY KEY (ID_CORRIDA, CUENTA2, AREA, TELEFONO)
);
GO
/* Correos que se arriban a CYBER en la asignación (antes email.PRG -> sub_mail.TXT).
   CYBER (RCVRY.JSP_CORREOS_486_BANBAJ) purga y agrega. */
IF OBJECT_ID('ops.CORREO') IS NULL
CREATE TABLE ops.CORREO (
    ID_CORRIDA  INT           NOT NULL,
    CUENTA2     VARCHAR(28)   NOT NULL,
    CORREO      VARCHAR(100)  NOT NULL,
    CAMPO_DAT   VARCHAR(10)   NOT NULL,
    CONSTRAINT PK_CORREO PRIMARY KEY (ID_CORRIDA, CUENTA2, CORREO)
);
GO
/* Status de CYBER para el blanqueo (antes status.prg: STATUS.SQL -> C:\STATUSBAJ.txt -> CYBSTATUS) */
IF OBJECT_ID('ops.STATUS_CYBER') IS NULL
CREATE TABLE ops.STATUS_CYBER (
    ID_CORRIDA  INT           NOT NULL,             -- corrida de asignación a la que pertenece
    NUM         INT           NOT NULL,
    CLIENTE     VARCHAR(10)   NULL,
    FOLIO       VARCHAR(20)   NULL,
    CUENTA      VARCHAR(28)   NULL,                 -- DMACCT (486-folio)
    STATUS      VARCHAR(10)   NULL,                 -- DMACRC2
    ACCION      VARCHAR(10)   NULL,                 -- DMACAC2
    FECHA       VARCHAR(30)   NULL,                 -- DMACDT2
    PESO        VARCHAR(10)   NULL,                 -- DMACSC2
    DMSSNUM     VARCHAR(28)   NULL,                 -- crédito del banco
    BLANQUEA    BIT           NOT NULL CONSTRAINT DF_STATUS_CYBER_B DEFAULT 0,
    MOTIVO      VARCHAR(60)   NULL,
    CONSTRAINT PK_STATUS_CYBER PRIMARY KEY (ID_CORRIDA, NUM)
);
GO
/* Lo que bajó de CYBER para cruzar: correos que ya tiene (email.PRG: cyadd.sql) y
   cuentas con teléfono activo (ges486.prg: TELs_486.sql) */
IF OBJECT_ID('ops.CORREO_CYBER') IS NULL
CREATE TABLE ops.CORREO_CYBER (
    ID_CORRIDA  INT           NOT NULL,
    CUENTA2     VARCHAR(28)   NOT NULL,
    CORREO      VARCHAR(100)  NOT NULL,
    CONSTRAINT PK_CORREO_CYBER PRIMARY KEY (ID_CORRIDA, CUENTA2, CORREO)
);
GO
IF OBJECT_ID('ops.TELEFONO_CYBER') IS NULL
CREATE TABLE ops.TELEFONO_CYBER (
    ID_CORRIDA  INT           NOT NULL,
    CUENTA2     VARCHAR(28)   NOT NULL,
    TELEFONOS   INT           NOT NULL,
    CONSTRAINT PK_TELEFONO_CYBER PRIMARY KEY (ID_CORRIDA, CUENTA2)
);
GO
/* Paso para lo que se baja de CYBER (ops.sp_bajar_cyber): no se guardan archivos en la máquina.
   Cada procedimiento copia lo que necesita a ops.* y vacía la tabla de paso. */
IF OBJECT_ID('stg.CYBER_STATUS') IS NULL
CREATE TABLE stg.CYBER_STATUS (CLIENTE NVARCHAR(10) NULL, FOLIO NVARCHAR(20) NULL, CUENTA NVARCHAR(28) NULL, STATUS NVARCHAR(10) NULL,
                               ACCION NVARCHAR(10) NULL, FECHA NVARCHAR(30) NULL, PESO NVARCHAR(10) NULL, DMSSNUM NVARCHAR(28) NULL);
GO
IF OBJECT_ID('stg.CYBER_CORREO') IS NULL
CREATE TABLE stg.CYBER_CORREO (CUENTA NVARCHAR(28) NULL, CORREO NVARCHAR(300) NULL);
GO
IF OBJECT_ID('stg.CYBER_TELEFONO') IS NULL
CREATE TABLE stg.CYBER_TELEFONO (CUENTA NVARCHAR(28) NULL, LADA NVARCHAR(10) NULL, TEL NVARCHAR(20) NULL);
GO
/* Para el arribo automático: cuentas activas del 486 en CYBER (DELQMST) y teléfonos que dejó el arribo del SCBTEL (PHONE_G1) */
IF OBJECT_ID('stg.CYBER_DELQMST_ACT') IS NULL
CREATE TABLE stg.CYBER_DELQMST_ACT (CUENTA NVARCHAR(28) NULL, DOMICILIO NVARCHAR(200) NULL);
GO
IF COL_LENGTH('stg.CYBER_DELQMST_ACT', 'DOMICILIO') IS NULL
    ALTER TABLE stg.CYBER_DELQMST_ACT ADD DOMICILIO NVARCHAR(200) NULL;
GO
/* DMHOSTUP de cada cuenta (texto de CYBER_HOSTUP_EXPR): la validación de saldos es por cuenta de la asignación */
IF COL_LENGTH('stg.CYBER_DELQMST_ACT', 'HOSTUP') IS NULL
    ALTER TABLE stg.CYBER_DELQMST_ACT ADD HOSTUP NVARCHAR(30) NULL;
GO
/* Lo que le faltaba a CYBER al terminar la asignación (foto antes de que existan los archivos).
   El arribo automático da por subido el SCBSDOS / SCBTEL cuando ya llegó lo pendiente,
   así funciona igual con cero o con muchas cuentas nuevas.
   TIPO: CUENTA (no activa en DELQMST), DOMICILIO (DMADDR1 distinto al enviado), TELEFONO (no está en PHONE_G1) */
IF OBJECT_ID('ops.ARRIBO_PENDIENTE') IS NULL
CREATE TABLE ops.ARRIBO_PENDIENTE (
    ID_CORRIDA  INT           NOT NULL,
    TIPO        VARCHAR(10)   NOT NULL,
    CUENTA      NVARCHAR(28)  NOT NULL,
    AREA        NVARCHAR(10)  NULL,
    TELEFONO    NVARCHAR(20)  NULL,
    VALOR       NVARCHAR(200) NULL,
    INDEX IX_ARRIBO_PENDIENTE CLUSTERED (ID_CORRIDA, TIPO, CUENTA)
);
GO
IF OBJECT_ID('stg.CYBER_PHONE_G1') IS NULL
CREATE TABLE stg.CYBER_PHONE_G1 (CUENTA NVARCHAR(28) NULL, AREA NVARCHAR(10) NULL, TELEFONO NVARCHAR(20) NULL);
GO
/* Validación de saldos del equipo: cuentas activas del 486 por fecha de DMHOSTUP.
   Si la fecha cambia al día y el número coincide con el SCBSDOS, ya se subieron los saldos. */
IF OBJECT_ID('stg.CYBER_HOSTUP') IS NULL
CREATE TABLE stg.CYBER_HOSTUP (FECHA NVARCHAR(30) NULL, CUENTAS INT NULL);
GO
/* Pagos que CYBER registró en el día (BAJ.sql: RCVRY.pmtfil), para cuadrar contra lo arribado */
IF OBJECT_ID('stg.CYBER_PAGO') IS NULL
CREATE TABLE stg.CYBER_PAGO (CUENTA NVARCHAR(28) NULL, MONTO NVARCHAR(30) NULL, FECHA NVARCHAR(20) NULL);
GO
/* Base maestra completa (todas las columnas, tal como llegó): por segmento se guardan
   dos versiones, la vigente (VIGENTE = 1) y la anterior (VIGENTE = 0). Cuando llega una
   nueva, la vigente pasa a anterior y la anterior se borra; si la corrida se revierte,
   la anterior vuelve a ser la vigente. La historia por cuenta
   queda en dat.HISTORIA_FOLIO. Los procesos solo toman las columnas de cfg.ARCHIVO_COLUMNA.
   Un renglón del archivo = un renglón con DATOS en JSON {"encabezado": "valor", …}.
   Consulta: SELECT JSON_VALUE(DATOS, '$."ACC_NUM"') FROM dat.BASE_RECIBIDA WHERE … */
IF OBJECT_ID('dat.BASE_RECIBIDA_ARCHIVO') IS NULL
CREATE TABLE dat.BASE_RECIBIDA_ARCHIVO (
    ID_CORRIDA   INT            NOT NULL,
    CODIGO       VARCHAR(50)    NOT NULL,
    CLIENTE      VARCHAR(10)    NOT NULL,
    ARCHIVO      NVARCHAR(512)  NOT NULL,
    ENCABEZADOS  NVARCHAR(MAX)  NOT NULL,          -- arreglo JSON con los encabezados en orden
    REGISTROS    INT            NOT NULL,
    FE_CARGA     DATETIME2(0)   NOT NULL CONSTRAINT DF_BASE_RECIBIDA_ARCHIVO_FE DEFAULT SYSDATETIME(),
    VIGENTE      BIT            NOT NULL CONSTRAINT DF_BASE_RECIBIDA_ARCHIVO_VIG DEFAULT 1,
    CONSTRAINT PK_BASE_RECIBIDA_ARCHIVO PRIMARY KEY (ID_CORRIDA, CODIGO)
);
GO
IF COL_LENGTH('dat.BASE_RECIBIDA_ARCHIVO', 'VIGENTE') IS NULL
    ALTER TABLE dat.BASE_RECIBIDA_ARCHIVO ADD VIGENTE BIT NOT NULL CONSTRAINT DF_BASE_RECIBIDA_ARCHIVO_VIG DEFAULT 1;
GO
IF OBJECT_ID('dat.BASE_RECIBIDA') IS NULL
CREATE TABLE dat.BASE_RECIBIDA (
    ID_CORRIDA  INT            NOT NULL,
    CODIGO      VARCHAR(50)    NOT NULL,
    FILA        INT            NOT NULL,           -- renglón del archivo
    DATOS       NVARCHAR(MAX)  NOT NULL,
    CONSTRAINT PK_BASE_RECIBIDA PRIMARY KEY (ID_CORRIDA, CODIGO, FILA)
);
GO
/* Último renglón conocido de la base maestra por cuenta (vistas de usuarios): se actualiza en cada
   asignación con la llave del archivo (cfg.ARCHIVO.LLAVE_DAT: RIESGO en TDC, DES_PROD en Consumo e Hipotecario).
   DATOS_ANT guarda el renglón anterior para revertir la corrida. */
IF OBJECT_ID('dat.BASE_MAESTRA_CUENTA') IS NULL
CREATE TABLE dat.BASE_MAESTRA_CUENTA (
    CLIENTE         VARCHAR(10)    NOT NULL,
    CODIGO          VARCHAR(50)    NOT NULL,           -- MAESTRA_TDC, MAESTRA_CONSUMO, MAESTRA_HIPO
    LLAVE           NVARCHAR(60)   NOT NULL,
    ID_CORRIDA      INT            NOT NULL,
    DATOS           NVARCHAR(MAX)  NOT NULL,
    ID_CORRIDA_ANT  INT            NULL,
    DATOS_ANT       NVARCHAR(MAX)  NULL,
    FE_CARGA        DATETIME2(0)   NOT NULL CONSTRAINT DF_BASE_MAESTRA_CUENTA_FE DEFAULT SYSDATETIME(),
    CONSTRAINT PK_BASE_MAESTRA_CUENTA PRIMARY KEY (CLIENTE, CODIGO, LLAVE)
);
GO
/* Lo que bajó de CYBER para las vistas de usuarios (directo de DELQMST y RPT_DAT_486_1 con cfg.CYBER_CAMPO): solo las
   columnas que pide alguna vista, como JSON por cuenta (CUENTA = DMACCT = DAT.CUENTA2) */
IF OBJECT_ID('dat.CYBER_DAT') IS NULL
CREATE TABLE dat.CYBER_DAT (
    CLIENTE     VARCHAR(10)    NOT NULL,
    CUENTA      VARCHAR(28)    NOT NULL,
    DATOS       NVARCHAR(MAX)  NOT NULL,
    ID_CORRIDA  INT            NULL,
    FE_CARGA    DATETIME2(0)   NOT NULL CONSTRAINT DF_CYBER_DAT_FE DEFAULT SYSDATETIME(),
    CONSTRAINT PK_CYBER_DAT PRIMARY KEY (CLIENTE, CUENTA)
);
GO
/* La base maestra vigente de cada segmento */
CREATE OR ALTER VIEW dat.v_BASE_VIGENTE
AS
SELECT a.CLIENTE, a.CODIGO, a.ID_CORRIDA, a.ARCHIVO, a.FE_CARGA, b.FILA, b.DATOS
FROM dat.BASE_RECIBIDA_ARCHIVO a
JOIN dat.BASE_RECIBIDA b ON b.ID_CORRIDA = a.ID_CORRIDA AND b.CODIGO = a.CODIGO
WHERE a.VIGENTE = 1;
GO
/* en el histórico la llave (CUENTA) es el riesgo (= DAT.RIESGO) en todos los segmentos; CTA_BANCO guarda la cuenta del banco que va a CYBER
   (en TDC la armada: últimos 4 dígitos de PRIME+4DIG + RFC). NULL = registro de antes del cambio. */
IF COL_LENGTH('dat.HISTORIA_FOLIO', 'CTA_BANCO') IS NULL
    ALTER TABLE dat.HISTORIA_FOLIO ADD CTA_BANCO VARCHAR(20) NULL;
GO
/* REUSA_FOLIO: 1 = renglón del que se toma el folio si la cuenta regresa (REA). 0 = periodo anterior del mismo riesgo
   que vino en historia.dbf: se conserva como registro, pero nunca se usa para repartir folios. */
IF COL_LENGTH('dat.HISTORIA_FOLIO', 'REUSA_FOLIO') IS NULL
    ALTER TABLE dat.HISTORIA_FOLIO ADD REUSA_FOLIO BIT NOT NULL CONSTRAINT DF_HISTORIA_FOLIO_REUSA DEFAULT 1;
GO
/* La reasignación busca por cuenta el renglón que reusa folio: el índice lo trae sin ir a la tabla */
IF NOT EXISTS (SELECT 1 FROM sys.index_columns ic JOIN sys.indexes i ON i.object_id = ic.object_id AND i.index_id = ic.index_id
               WHERE i.object_id = OBJECT_ID('dat.HISTORIA_FOLIO') AND i.name = 'IX_HISTORIA_FOLIO_CUENTA'
                 AND COL_NAME(ic.object_id, ic.column_id) = 'REUSA_FOLIO')
    CREATE INDEX IX_HISTORIA_FOLIO_CUENTA ON dat.HISTORIA_FOLIO (CLIENTE, CUENTA, FE_ALTA DESC) INCLUDE (FOLIO, ESTATUS, REUSA_FOLIO)
        WITH (DROP_EXISTING = ON);
GO
/* Bases creadas antes: RIESGO en el histórico (para arribar pagos de cuentas retiradas) */
IF COL_LENGTH('dat.HISTORIA_FOLIO', 'RIESGO') IS NULL
    ALTER TABLE dat.HISTORIA_FOLIO ADD RIESGO VARCHAR(35) NULL;
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_HISTORIA_FOLIO_RIESGO')
    CREATE INDEX IX_HISTORIA_FOLIO_RIESGO ON dat.HISTORIA_FOLIO (CLIENTE, RIESGO);
GO
/* Encabezados de cada archivo cargado (para el correo de validación y cfg.sp_layout_cambiar) */
IF COL_LENGTH('ops.ARCHIVO_CARGADO', 'ENCABEZADOS') IS NULL
    ALTER TABLE ops.ARCHIVO_CARGADO ADD ENCABEZADOS NVARCHAR(MAX) NULL, COLUMNAS INT NULL, CODIGO VARCHAR(50) NULL;
GO
/* Resultado de la validación de la entrada (layout y datos) por corrida, archivo y regla.
   DETIENE = 1: superó la tolerancia y detuvo el proceso. */
/* Huella de cada archivo leído (validación ARCHIVO_IGUAL): renglones y suma de comprobación del contenido */
IF OBJECT_ID('ops.ARCHIVO_HUELLA') IS NULL
CREATE TABLE ops.ARCHIVO_HUELLA (
    ID_CORRIDA  INT          NOT NULL,
    CODIGO      VARCHAR(50)  NOT NULL,
    FILAS       INT          NOT NULL,
    HUELLA      BIGINT       NULL,
    FECHA       DATETIME2(0) NOT NULL CONSTRAINT DF_ARCHIVO_HUELLA_FE DEFAULT SYSDATETIME(),
    CONSTRAINT PK_ARCHIVO_HUELLA PRIMARY KEY (ID_CORRIDA, CODIGO)
);
GO
IF OBJECT_ID('ops.VALIDACION_ENTRADA') IS NULL
CREATE TABLE ops.VALIDACION_ENTRADA (
    ID          INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_VALIDACION_ENTRADA PRIMARY KEY,
    ID_CORRIDA  INT            NOT NULL,
    CODIGO      VARCHAR(50)    NOT NULL,           -- archivo
    TIPO        VARCHAR(15)    NOT NULL,           -- LAYOUT o el TIPO de cfg.VALIDACION_DATO
    CAMPO       SYSNAME        NULL,
    ESPERADO    NVARCHAR(400)  NULL,               -- encabezado buscado, catálogo, tope…
    REVISADOS   INT            NULL,
    ANOMALOS    INT            NULL,
    PCT         DECIMAL(7,2)   NULL,
    PCT_MAX     DECIMAL(5,2)   NULL,
    EJEMPLOS    NVARCHAR(1000) NULL,               -- renglón y valor enmascarado (o el valor de catálogo, que no es dato personal)
    DETIENE     BIT            NOT NULL,
    FECHA       DATETIME2(0)   NOT NULL CONSTRAINT DF_VALIDACION_ENTRADA_FE DEFAULT SYSDATETIME()
);
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_VALIDACION_ENTRADA_CORRIDA')
    CREATE INDEX IX_VALIDACION_ENTRADA_CORRIDA ON ops.VALIDACION_ENTRADA (ID_CORRIDA, CODIGO);
GO
/* Saldos de temporada (descuentos navideños, REQ 2026-091785/787): qué columnas tomó cada base en cada corrida */
IF OBJECT_ID('ops.TEMPORADA_SALDOS') IS NULL
CREATE TABLE ops.TEMPORADA_SALDOS (
    ID_CORRIDA      INT            NOT NULL,
    CODIGO          VARCHAR(50)    NOT NULL,           -- MAESTRA_TDC, MAESTRA_CONSUMO
    MES             NVARCHAR(12)   NOT NULL,           -- mes de la temporada que se aplicó (NOVIEMBRE…FEBRERO)
    MES_SIGUIENTE   NVARCHAR(12)   NULL,               -- NULL = último mes: SALDO2 en 0
    COLUMNA_SALDO1  NVARCHAR(200)  NULL,
    COLUMNA_SALDO2  NVARCHAR(200)  NULL,
    FECHA           DATETIME2(0)   NOT NULL CONSTRAINT DF_TEMPORADA_SALDOS_FE DEFAULT SYSDATETIME(),
    CONSTRAINT PK_TEMPORADA_SALDOS PRIMARY KEY (ID_CORRIDA, CODIGO)
);
GO
/* Cuentas a las que la actualización les cambió SALDO1-3 por la temporada (van a CYBER en el script ACT_PVS_REE) */
IF OBJECT_ID('ops.TEMPORADA_CAMBIO') IS NULL
CREATE TABLE ops.TEMPORADA_CAMBIO (
    ID_CORRIDA  INT            NOT NULL,
    CUENTA      VARCHAR(30)    NOT NULL,
    CUENTA2     VARCHAR(28)    NULL,
    SALDO1_ANT  DECIMAL(18,2)  NULL,
    SALDO2_ANT  DECIMAL(18,2)  NULL,
    SALDO3_ANT  DECIMAL(18,2)  NULL,
    SALDO1      DECIMAL(18,2)  NULL,
    SALDO2      DECIMAL(18,2)  NULL,
    SALDO3      DECIMAL(18,2)  NULL,
    CONSTRAINT PK_TEMPORADA_CAMBIO PRIMARY KEY (ID_CORRIDA, CUENTA)
);
GO
