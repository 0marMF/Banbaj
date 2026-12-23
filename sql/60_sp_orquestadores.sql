USE [BNABAJ_486];   -- base del 486 (si la instalas con otro nombre, cámbialo aquí)
GO
/* =====================================================================
   Banbaj · 60 Orquestadores (un SP por proceso)
   ---------------------------------------------------------------------
   ops.sp_asignacion_486      reemplaza paso.prg (+ asig_bases, asi486)
   ops.sp_actualizacion_486   reemplaza saldos.prg y pagos.prg
   ops.sp_retiro_solicitud    retiro fuera de proceso por folio o riesgo (sql/32)

   Avisos a Operación: ops.sp_avisar después del arribo (sql/70).
   Los archivos planos quedan en ops.SALIDA_LINEA y los scripts de CYBER en
   ops.CYBER_SCRIPT; se escriben con ops.sp_exportar_salidas y se arriban a mano.

   @aplicar_retiro NULL (default): retiro automático (sql/77).
   Con RETIRO_AUTOMATICO = 1 las devoluciones se aplican solas si ningún segmento
   supera el tope (RETIRO_TOPE_PCT_ASIG / _ACT, 50 %); si lo supera quedan en
   ops.DEVOLUCION para revisión y se avisa al equipo de asignaciones (HALLAZGO_486).
   Al terminar OK, ops.sp_retiro_cerrar escribe archivos, ZIP y correo de
   devolución, ejecuta RETIRO en CYBER y copia la devolución a CYBER.
   @aplicar_retiro = 1 aplica sin tope; 0 deja todo para revisión
   (se aplica después con EXEC ops.sp_retiro <id>; EXEC ops.sp_retiro_cerrar <id>;).
   ===================================================================== */
SET NOCOUNT ON;
GO

/* Homologa cada tabla de entrada cargada en la corrida */
CREATE OR ALTER PROCEDURE ops.sp_homologar_entradas
    @id_corrida INT
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @t SYSNAME;
    DECLARE cur CURSOR LOCAL FAST_FORWARD FOR
        SELECT a.TABLA_DESTINO
        FROM cfg.ARCHIVO a
        JOIN ops.ARCHIVO_CARGADO c ON c.ID_ARCHIVO = a.ID_ARCHIVO AND c.ID_CORRIDA = @id_corrida AND c.ESTATUS = 'CARGADO'
        ORDER BY a.ORDEN;
    OPEN cur;
    FETCH NEXT FROM cur INTO @t;
    WHILE @@FETCH_STATUS = 0
    BEGIN
        EXEC ops.sp_homologar @id_corrida, @t;
        FETCH NEXT FROM cur INTO @t;
    END;
    CLOSE cur; DEALLOCATE cur;
    /* Saldos de temporada (sql/24): SALDO3 = 0 y vacíos en 0 en las bases que tomaron columnas del mes */
    EXEC ops.sp_temporada_ceros @id_corrida;
    /* Último renglón de cada base maestra por cuenta (ya con la llave derivada de la homologación) */
    DECLARE @a INT;
    DECLARE cg CURSOR LOCAL FAST_FORWARD FOR
        SELECT a.ID_ARCHIVO FROM cfg.ARCHIVO a
        JOIN ops.ARCHIVO_CARGADO c ON c.ID_ARCHIVO = a.ID_ARCHIVO AND c.ID_CORRIDA = @id_corrida AND c.ESTATUS = 'CARGADO'
        WHERE a.GUARDAR_COMPLETO = 1 AND a.LLAVE_DAT IS NOT NULL ORDER BY a.ORDEN;
    OPEN cg; FETCH NEXT FROM cg INTO @a;
    WHILE @@FETCH_STATUS = 0
    BEGIN
        EXEC ops.sp_base_maestra_cuenta_guardar @id_corrida, @a;
        FETCH NEXT FROM cg INTO @a;
    END;
    CLOSE cg; DEALLOCATE cg;
END;
GO

CREATE OR ALTER PROCEDURE ops.sp_asignacion_486
    @fecha             DATE    = NULL,
    @hora_llegada      TIME(0) = NULL,
    @forzar_devolucion BIT     = 0,
    @aplicar_retiro    BIT     = NULL,     -- NULL = automático (RETIRO_AUTOMATICO y tope); 1 = aplica; 0 = queda para revisión
    @id_corrida        INT     = NULL OUTPUT,
    @sin_correos       BIT     = 0,        -- 1 = sin correos a Operación y AEM (los de Asignaciones sí salen)
    @sin_cyber         BIT     = 0         -- 1 = nada se ejecuta en CYBER y sin arribo automático; archivos completos
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @cliente VARCHAR(10) = '486';
    DECLARE @recibidos INT, @msg NVARCHAR(4000), @json NVARCHAR(MAX);
    SET @fecha = ISNULL(@fecha, CAST(GETDATE() AS DATE));

    /* La asignación siempre llega después de la actualización del día */
    IF ISNULL(cfg.fn_param(@cliente, 'ASIG_REQUIERE_ACT'), '1') = '1'
       AND NOT EXISTS (SELECT 1 FROM ops.CORRIDA WHERE CLIENTE = @cliente AND PROCESO = 'ACT' AND FECHA_PROCESO >= @fecha AND ESTATUS = 'OK')
        THROW 50110, 'Primero debe terminar OK la actualización del mismo día o de uno posterior (parámetro ASIG_REQUIERE_ACT).', 1;

    EXEC ops.sp_corrida_iniciar @cliente, 'ASIG', @fecha, @hora_llegada, @id_corrida OUTPUT;
    EXEC ops.sp_corrida_silencio @id_corrida, @sin_correos, @sin_cyber;
    /* Correo de inicio de asignación a Operación */
    SET @json = (SELECT @id_corrida AS CORRIDA, ISNULL(CONVERT(VARCHAR(5), @hora_llegada, 108), 'sin registrar') AS HORA_LLEGADA FOR JSON PATH, WITHOUT_ARRAY_WRAPPER);
    EXEC mail.sp_enviar @plantilla = 'INICIO_ASIG_486', @id_corrida = @id_corrida, @valores = @json;

    BEGIN TRY
        EXEC ops.sp_respaldo           @id_corrida;
        EXEC ops.sp_cargar_proceso     @id_corrida, @recibidos OUTPUT;
        EXEC ops.sp_homologar_entradas @id_corrida;
        EXEC ops.sp_validar            @id_corrida, 'POST_CARGA';
        EXEC ops.sp_asig_unir_layout   @id_corrida;
        EXEC ops.sp_homologar          @id_corrida, 'stg.LAYOUT_486';
        EXEC ops.sp_asig_devolucion    @id_corrida, @forzar_devolucion;
        IF @aplicar_retiro IS NULL
            EXEC ops.sp_retiro_decidir @id_corrida, @aplicar_retiro OUTPUT;   -- tope por segmento con el DAT antes de las altas
        EXEC ops.sp_asig_existentes    @id_corrida;                    -- existentes: teléfonos tal como llegan
        EXEC ops.sp_telefonos_refrescar_cyber @id_corrida;             -- quejas (telbaj) y plan de numeración vigentes de CYBER
        EXEC ops.sp_asig_normalizar_telefonos @id_corrida;             -- nuevas y reasignadas: op9.prg (AREA + TELEFONO)
        EXEC ops.sp_validar            @id_corrida, 'PRE_ALTA';
        EXEC ops.sp_asig_alta          @id_corrida;
        EXEC ops.sp_etiqueta6_blanqueo @id_corrida;                    -- REE fuera si el tramo (SEG) ya no es elegible (va en el SCBSDOS)
        IF @aplicar_retiro = 1
            EXEC ops.sp_retiro         @id_corrida;                    -- genera también los archivos del retiro
        EXEC ops.sp_telefonos          @id_corrida;                    -- solo en asignación: CYBER purga y agrega
        EXEC ops.sp_correos            @id_corrida;                    -- email.PRG / act_mail.prg: CYBER purga y agrega
        EXEC ops.sp_generar_salidas    @id_corrida, 'ASIG';            -- SCBSDOS, SCBTEL, sub_mst, sub_mail, gescar NVA, REA y SINTEL
        EXEC ops.sp_cuadre_corrida     @id_corrida;                    -- conteos: bases = layout + excluidas; cada cuenta en DAT/devolución/baja; SCBSDOS = DAT

        SET @msg = CONCAT(N'Archivos: ', @recibidos,
                          N' · devoluciones: ', (SELECT COUNT(*) FROM ops.DEVOLUCION WHERE ID_CORRIDA = @id_corrida),
                          CASE WHEN ISNULL(@aplicar_retiro, 0) = 0 AND EXISTS (SELECT 1 FROM ops.DEVOLUCION WHERE ID_CORRIDA = @id_corrida AND PROCESADA = 0)
                               THEN N' (pendientes de aplicar con ops.sp_retiro)' ELSE N'' END);
        EXEC ops.sp_corrida_finalizar @id_corrida, 'OK', @msg;
        /* Lo que sigue (después del CATCH, ya con la corrida en OK): foto de CYBER para el arribo automático,
           archivos + aviso a asignaciones (o cierre del retiro con ZIP y correo de devolución).
           La depuración en CYBER y la confirmación las hace ops.sp_arribo_automatico en las vueltas siguientes.
           Diagrama: docs/flujo/02_asignacion.md */
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
        SET @msg = ERROR_MESSAGE();
        DECLARE @estatus VARCHAR(15) = ops.fn_estatus_fallo(ERROR_NUMBER());
        EXEC ops.sp_corrida_finalizar @id_corrida, @estatus, @msg;
        EXEC ops.sp_retroceso_automatico @id_corrida;
        THROW;
    END CATCH;

    /* Ya terminó OK: lo que sigue no cambia el estatus de la corrida si falla (queda en la bitácora) */
    /* Foto de lo que le falta a CYBER para el arribo automático (antes de escribir archivos) */
    IF ISNULL(cfg.fn_param(@cliente, 'ARRIBO_AUTOMATICO'), '0') = '1' AND ops.fn_corrida_sin_cyber(@id_corrida) = 0
    BEGIN
        IF EXISTS (SELECT 1 FROM sys.servers WHERE name = ISNULL(cfg.fn_param(@cliente, 'CYBER_LINKED_SERVER'), 'CYBER'))
        BEGIN
            BEGIN TRY
                EXEC ops.sp_arribo_base @id_corrida;
            END TRY
            BEGIN CATCH
                SET @msg = CONCAT(N'No se pudo tomar la foto de CYBER; se toma en la primera vuelta del arribo: ', ERROR_MESSAGE());
                EXEC ops.sp_log @id_corrida, 'ARRIBO BASE', 'AVISO', NULL, @msg;
            END CATCH;
        END
        ELSE
            EXEC ops.sp_log @id_corrida, 'ARRIBO BASE', 'AVISO', NULL, N'Sin servidor vinculado a CYBER: la foto se toma en la primera vuelta del arribo';
    END;
    /* Retiro automático: archivos, ZIP y correo, y RETIRO en CYBER */
    /* Sin retiro: solo se escriben los archivos (EXPORTAR_AUTOMATICO); con retiro, sp_retiro_cerrar los escribe con el ZIP */
    IF @aplicar_retiro = 1 AND ISNULL(cfg.fn_param(@cliente, 'RETIRO_AUTOMATICO'), '0') = '1'
    BEGIN
        BEGIN TRY
            EXEC ops.sp_retiro_cerrar @id_corrida;
        END TRY
        BEGIN CATCH
            SET @msg = ERROR_MESSAGE();
            EXEC ops.sp_log @id_corrida, 'RETIRO CERRAR', 'ERROR', NULL, @msg;
        END CATCH;
    END
    ELSE
        EXEC ops.sp_exportar_auto @id_corrida;
    /* Reportes a Operación: DAT, teléfonos y correos en ZIP con contraseña (antes dat486.prg) */
    EXEC ops.sp_reportes_operacion_auto @id_corrida;
    /* Vistas de usuarios: las cuentas nuevas salen sin datos de CYBER hasta que suben los saldos (se refresca otra vez en el arribo) */
    BEGIN TRY
        EXEC ops.sp_vistas_usuario_refrescar @id_corrida;
    END TRY
    BEGIN CATCH
        SET @msg = ERROR_MESSAGE();
        EXEC ops.sp_log @id_corrida, 'VISTAS USUARIO', 'ERROR', NULL, @msg;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE ops.sp_actualizacion_486
    @fecha          DATE    = NULL,
    @hora_llegada   TIME(0) = NULL,
    @aplicar_retiro BIT     = NULL,        -- NULL = automático (RETIRO_AUTOMATICO y tope); 1 = aplica; 0 = queda para revisión
    @id_corrida     INT     = NULL OUTPUT,
    @sin_correos    BIT     = 0,           -- 1 = sin correos a Operación y AEM (los de Asignaciones sí salen)
    @sin_cyber      BIT     = 0            -- 1 = nada se ejecuta en CYBER (PVS, REE, pagos mínimos, retiro); archivos completos
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @cliente VARCHAR(10) = '486';
    DECLARE @recibidos INT, @msg NVARCHAR(4000), @json NVARCHAR(MAX);
    EXEC ops.sp_corrida_iniciar @cliente, 'ACT', @fecha, @hora_llegada, @id_corrida OUTPUT;
    EXEC ops.sp_corrida_silencio @id_corrida, @sin_correos, @sin_cyber;

    BEGIN TRY
        EXEC ops.sp_respaldo           @id_corrida;
        EXEC ops.sp_cargar_proceso     @id_corrida, @recibidos OUTPUT;
        EXEC ops.sp_homologar_entradas @id_corrida;
        EXEC ops.sp_validar            @id_corrida, 'POST_CARGA';     -- pagos negativos (se excluyen y se avisa), pagos a T-1 (alerta)
        EXEC ops.sp_act_preparar       @id_corrida;
        EXEC ops.sp_validar            @id_corrida, 'RETIRO';         -- criterios de retiro -> ops.DEVOLUCION
        IF @aplicar_retiro IS NULL
            EXEC ops.sp_retiro_decidir @id_corrida, @aplicar_retiro OUTPUT;   -- tope por segmento
        EXEC ops.sp_act_aplicar        @id_corrida;
        EXEC ops.sp_act_pagos          @id_corrida;
        EXEC ops.sp_homologar          @id_corrida, 'dat.DAT_486';     -- estructura.prg: REE por segmento, tramo y tipo
        EXEC ops.sp_temporada_act      @id_corrida;                    -- saldos de temporada: SALDO1-3 con el mes de la corrida (sql/24)
        EXEC ops.sp_etiqueta6_blanqueo @id_corrida;                    -- REE (ETIQUETA6) fuera si el tramo (SEG) ya no es elegible
        IF @aplicar_retiro = 1
            EXEC ops.sp_retiro         @id_corrida;
        EXEC ops.sp_act_script_pvs_ree @id_corrida;                    -- PVS y REE a CYBER por script (ya no se arriba SCBSDOS en la actualización)
        EXEC ops.sp_generar_salidas    @id_corrida, 'ACT';             -- SCBPAG

        SET @msg = CONCAT(N'Archivos: ', @recibidos,
                          N' · devoluciones: ', (SELECT COUNT(*) FROM ops.DEVOLUCION WHERE ID_CORRIDA = @id_corrida),
                          CASE WHEN ISNULL(@aplicar_retiro, 0) = 0 AND EXISTS (SELECT 1 FROM ops.DEVOLUCION WHERE ID_CORRIDA = @id_corrida AND PROCESADA = 0)
                               THEN N' (pendientes de aplicar con ops.sp_retiro)' ELSE N'' END);
        EXEC ops.sp_corrida_finalizar @id_corrida, 'OK', @msg;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
        SET @msg = ERROR_MESSAGE();
        DECLARE @estatus VARCHAR(15) = ops.fn_estatus_fallo(ERROR_NUMBER());
        EXEC ops.sp_corrida_finalizar @id_corrida, @estatus, @msg;
        EXEC ops.sp_retroceso_automatico @id_corrida;
        THROW;
    END CATCH;

    /* Retiro automático: archivos, ZIP y correo, y RETIRO en CYBER */
    /* Sin retiro: solo se escriben los archivos (EXPORTAR_AUTOMATICO); con retiro, sp_retiro_cerrar los escribe con el ZIP */
    IF @aplicar_retiro = 1 AND ISNULL(cfg.fn_param(@cliente, 'RETIRO_AUTOMATICO'), '0') = '1'
    BEGIN
        BEGIN TRY
            EXEC ops.sp_retiro_cerrar @id_corrida;
        END TRY
        BEGIN CATCH
            SET @msg = ERROR_MESSAGE();
            EXEC ops.sp_log @id_corrida, 'RETIRO CERRAR', 'ERROR', NULL, @msg;
        END CATCH;
    END
    ELSE
        EXEC ops.sp_exportar_auto @id_corrida;
    /* Saldos, vencido, pago mínimo y PVS/REE en CYBER por el servidor vinculado (antes a mano en Oracle) */
    IF ISNULL(cfg.fn_param(@cliente, 'ACT_CYBER_AUTOMATICO'), '0') = '1'
    BEGIN
        BEGIN TRY
            EXEC ops.sp_act_cyber @id_corrida;
        END TRY
        BEGIN CATCH
            SET @msg = ERROR_MESSAGE();
            EXEC ops.sp_log @id_corrida, 'ACT CYBER', 'ERROR', NULL, @msg;
        END CATCH;
    END;
    /* Reportes a Operación: DAT, teléfonos y correos en ZIP con contraseña (antes dat486.prg) */
    EXEC ops.sp_reportes_operacion_auto @id_corrida;
    /* Vistas de usuarios (AEM, MIS): bajada de CYBER (DELQMST, RPT_DAT_486_1) y tablas de cada usuario (VISTAS_USUARIO) */
    BEGIN TRY
        EXEC ops.sp_vistas_usuario_refrescar @id_corrida;
    END TRY
    BEGIN CATCH
        SET @msg = ERROR_MESSAGE();
        EXEC ops.sp_log @id_corrida, 'VISTAS USUARIO', 'ERROR', NULL, @msg;
    END CATCH;
END;
GO

/* =====================================================================
   Operación diaria (job "Banbaj 486 diario", por pasos)
   ---------------------------------------------------------------------
   Todos los días hábiles llega la actualización de saldos y pagos; las bases
   maestras (asignación, una por segmento) pueden llegar o no, y a veces tarde.
   El job corre cada 30 minutos, de lunes a viernes, seis pasos; ninguno
   repite lo que ya quedó hecho:
     1. ops.sp_paso_actualizacion  si llegaron los archivos y no ha corrido hoy
     2. ops.sp_paso_cuadre         cuadre de pagos contra CYBER
     3. ops.sp_paso_asignacion     las bases que no ha cargado ninguna corrida, de
                                   la carpeta de hoy y de los últimos ASIG_DIAS_ATRAS
                                   días, de la más vieja a la más nueva, cada una con
                                   la fecha de su nombre (la fecha en que llegó).
                                   Solo con la actualización de hoy terminada OK.
     4. ops.sp_paso_arribo         arribo de las asignaciones de hoy
     5. ops.sp_paso_correos        avisa si Database Mail tiene correos fallidos
                                   (se reenvían a mano con ops.sp_reenviar_correos)
     6. ops.sp_paso_cierre         desde CIERRE_DIARIO_HORA, el correo de cierre del día
                                   con la conciliación DAT contra CYBER (sql/64)
   Si la actualización, la asignación o el arribo fallan, el job se bloquea
   (sql/62): los pasos 1 a 4 esperan a que se libere; 5 y 6 siguen.
   ops.sp_diario_486 corre los seis en orden (a mano o con el job anterior).
   Si una corrida falla, el DAT regresa solo a como estaba
   (ops.sp_retroceso_automatico); se corrige la causa y se vuelve a correr a mano.
   ===================================================================== */
CREATE OR ALTER PROCEDURE ops.sp_archivos_presentes
    @cliente         VARCHAR(10),
    @proceso         VARCHAR(10),
    @fecha           DATE,
    @n               INT OUTPUT,
    @solo_pendientes BIT = 0,        -- 1 = solo bases que ninguna corrida ha cargado (por archivo)
    @copiando        NVARCHAR(1000) = NULL OUTPUT   -- archivos que se modificaron hace menos de ARCHIVO_MIN_ESTABLE minutos
AS
BEGIN
    SET NOCOUNT ON;
    SET @n = 0;
    SET @copiando = NULL;
    DECLARE @ruta NVARCHAR(400), @patron NVARCHAR(200), @ruta_ant NVARCHAR(400) = N'', @base BIT, @nom NVARCHAR(512), @min INT,
            @estable INT = ISNULL(TRY_CONVERT(INT, cfg.fn_param(@cliente, 'ARCHIVO_MIN_ESTABLE')), 10);
    DECLARE @dir TABLE (subdirectory NVARCHAR(512), depth INT, [file] INT);
    DECLARE cur CURSOR LOCAL FAST_FORWARD FOR
        SELECT cfg.fn_ruta(RUTA, @fecha),
               REPLACE(REPLACE(REPLACE(PATRON_NOMBRE,
                   N'{AAAAMMDD}',   CONVERT(CHAR(8), @fecha, 112)),
                   N'{DD-MM-AAAA}', REPLACE(CONVERT(CHAR(10), @fecha, 105), '.', '-')),
                   N'{AAAA-MM-DD}', CONVERT(CHAR(10), @fecha, 23)),
               CASE WHEN a.PROCESO = 'ASIG' AND a.SEGMENTO2 IS NOT NULL THEN 1 ELSE 0 END
        FROM cfg.ARCHIVO a WHERE a.CLIENTE = @cliente AND a.PROCESO = @proceso AND a.ACTIVO = 1
        ORDER BY 1;
    OPEN cur;
    FETCH NEXT FROM cur INTO @ruta, @patron, @base;
    WHILE @@FETCH_STATUS = 0
    BEGIN
        IF @ruta <> @ruta_ant
        BEGIN
            DELETE FROM @dir;
            INSERT INTO @dir EXEC master.sys.xp_dirtree @ruta, 1, 1;
            SET @ruta_ant = @ruta;
        END;
        SET @nom = NULL;
        SELECT TOP (1) @nom = d.subdirectory FROM @dir d WHERE d.[file] = 1 AND d.subdirectory LIKE @patron COLLATE Latin1_General_CI_AI
                   AND NOT (@solo_pendientes = 1 AND @base = 1 AND EXISTS (
                        SELECT 1 FROM ops.ARCHIVO_CARGADO ac JOIN ops.CORRIDA c ON c.ID_CORRIDA = ac.ID_CORRIDA
                        WHERE ac.RUTA = @ruta + d.subdirectory AND ac.ESTATUS <> 'NO_RECIBIDO' AND c.ESTATUS <> 'REVERTIDA' AND c.PROCESO = 'ASIG'))
        ORDER BY cfg.fn_fecha_nombre(d.subdirectory) DESC, d.subdirectory DESC;
        IF @nom IS NOT NULL
        BEGIN
            SET @n += 1;
            IF @estable > 0
            BEGIN
                EXEC ops.sp_archivo_minutos @ruta, @nom, @min OUTPUT;
                IF @min < @estable
                    SET @copiando = LEFT(CONCAT(@copiando + N', ', @nom, N' (', @min, N' min)'), 1000);
            END;
        END;
        FETCH NEXT FROM cur INTO @ruta, @patron, @base;
    END;
    CLOSE cur; DEALLOCATE cur;
END;
GO

/* Bases maestras que ninguna corrida ha cargado: carpeta de @fecha y de los @dias anteriores (ASIG_DIAS_ATRAS).
   FECHA_BASE = la fecha del nombre ("BASE MAESTRA_CONSUMO 09-12-2026 - SERTEC") o, si no trae, la de la carpeta.
   Una base cuenta como cargada si aparece en ops.ARCHIVO_CARGADO de una corrida no revertida (aunque haya fallado:
   se corrige y se corre a mano, o se revierte y el job la vuelve a tomar).
   Llena #bases si quien llama la creó; con @mostrar = 1 además la regresa. */
CREATE OR ALTER PROCEDURE ops.sp_bases_pendientes
    @cliente VARCHAR(10) = '486',
    @fecha   DATE        = NULL,
    @dias    INT         = NULL,
    @mostrar BIT         = 1
AS
BEGIN
    SET NOCOUNT ON;
    SET @fecha = ISNULL(@fecha, CAST(GETDATE() AS DATE));
    SET @dias = ISNULL(@dias, ISNULL(TRY_CONVERT(INT, cfg.fn_param(@cliente, 'ASIG_DIAS_ATRAS')), 5));
    DECLARE @t TABLE (ID_ARCHIVO INT, CODIGO VARCHAR(50), SEGMENTO2 VARCHAR(30), CARPETA NVARCHAR(400), ARCHIVO NVARCHAR(512),
                      FECHA_BASE DATE, FECHA_CARPETA DATE);
    DECLARE @dir TABLE (subdirectory NVARCHAR(512), depth INT, [file] INT);
    DECLARE @k INT = 0, @f DATE, @ruta NVARCHAR(400), @ruta_ant NVARCHAR(400), @id INT, @cod VARCHAR(50), @seg VARCHAR(30), @patron NVARCHAR(200);
    WHILE @k <= @dias
    BEGIN
        SET @f = DATEADD(DAY, -@k, @fecha);
        SET @ruta_ant = N'';
        DECLARE ca CURSOR LOCAL FAST_FORWARD FOR
            SELECT a.ID_ARCHIVO, a.CODIGO, a.SEGMENTO2, cfg.fn_ruta(a.RUTA, @f),
                   REPLACE(REPLACE(REPLACE(a.PATRON_NOMBRE, N'{AAAAMMDD}', N'%'), N'{DD-MM-AAAA}', N'%'), N'{AAAA-MM-DD}', N'%')
            FROM cfg.ARCHIVO a
            WHERE a.CLIENTE = @cliente AND a.PROCESO = 'ASIG' AND a.ACTIVO = 1 AND a.SEGMENTO2 IS NOT NULL
            ORDER BY 4, a.ORDEN;
        OPEN ca; FETCH NEXT FROM ca INTO @id, @cod, @seg, @ruta, @patron;
        WHILE @@FETCH_STATUS = 0
        BEGIN
            IF @ruta <> @ruta_ant
            BEGIN
                DELETE FROM @dir;
                BEGIN TRY
                    INSERT INTO @dir EXEC master.sys.xp_dirtree @ruta, 1, 1;
                END TRY
                BEGIN CATCH
                END CATCH;
                SET @ruta_ant = @ruta;
            END;
            INSERT INTO @t (ID_ARCHIVO, CODIGO, SEGMENTO2, CARPETA, ARCHIVO, FECHA_BASE, FECHA_CARPETA)
            SELECT @id, @cod, @seg, @ruta, d.subdirectory, ISNULL(cfg.fn_fecha_nombre(d.subdirectory), @f), @f
            FROM @dir d
            WHERE d.[file] = 1 AND d.subdirectory LIKE @patron COLLATE Latin1_General_CI_AI
              AND NOT EXISTS (SELECT 1 FROM @t x WHERE x.CARPETA = @ruta AND x.ARCHIVO = d.subdirectory)
              AND NOT EXISTS (SELECT 1 FROM ops.ARCHIVO_CARGADO ac JOIN ops.CORRIDA c ON c.ID_CORRIDA = ac.ID_CORRIDA
                              WHERE ac.RUTA = @ruta + d.subdirectory AND ac.ESTATUS <> 'NO_RECIBIDO'
                                AND c.ESTATUS <> 'REVERTIDA' AND c.PROCESO = 'ASIG');
            FETCH NEXT FROM ca INTO @id, @cod, @seg, @ruta, @patron;
        END;
        CLOSE ca; DEALLOCATE ca;
        SET @k += 1;
    END;
    DELETE FROM @t WHERE FECHA_BASE > @fecha OR FECHA_BASE < DATEADD(DAY, -@dias, @fecha);
    IF OBJECT_ID('tempdb..#bases') IS NOT NULL
        INSERT INTO #bases (ID_ARCHIVO, CODIGO, SEGMENTO2, CARPETA, ARCHIVO, FECHA_BASE, FECHA_CARPETA)
        SELECT ID_ARCHIVO, CODIGO, SEGMENTO2, CARPETA, ARCHIVO, FECHA_BASE, FECHA_CARPETA FROM @t;
    IF @mostrar = 1
        SELECT CODIGO, SEGMENTO2, FECHA_BASE, CARPETA + ARCHIVO AS RUTA FROM @t ORDER BY FECHA_BASE, CODIGO, ARCHIVO;
END;
GO

/* Paso 1 del job: actualización del día */
CREATE OR ALTER PROCEDURE ops.sp_paso_actualizacion
    @fecha     DATE          = NULL,
    @resultado NVARCHAR(400) = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @cliente VARCHAR(10) = '486', @n INT, @id INT, @hora TIME(0) = CAST(GETDATE() AS TIME(0)), @cop NVARCHAR(1000),
            @desde BIGINT = ISNULL((SELECT MAX(ID) FROM ops.BITACORA), 0);
    SET @fecha = ISNULL(@fecha, CAST(GETDATE() AS DATE));
    SET @resultado = ops.fn_job_bloqueo();
    IF @resultado IS NOT NULL
    BEGIN
        SELECT N'1 ACTUALIZACION' AS PASO, @resultado AS RESULTADO;
        RETURN;
    END;
    IF EXISTS (SELECT 1 FROM ops.CORRIDA WHERE CLIENTE = @cliente AND PROCESO = 'ACT' AND FECHA_PROCESO = @fecha AND ESTATUS <> 'REVERTIDA')
        SET @resultado = CASE WHEN EXISTS (SELECT 1 FROM ops.CORRIDA WHERE CLIENTE = @cliente AND PROCESO = 'ACT' AND FECHA_PROCESO = @fecha AND ESTATUS = 'OK')
                              THEN N'ACTUALIZACION DEL DIA OK' ELSE N'ACTUALIZACION DEL DIA SIN TERMINAR OK' END;
    ELSE
    BEGIN
        EXEC ops.sp_archivos_presentes @cliente, 'ACT', @fecha, @n OUTPUT, @copiando = @cop OUTPUT;
        IF @n = 0
            SET @resultado = N'ESPERANDO ACTUALIZACION';
        ELSE IF @cop IS NOT NULL
            SET @resultado = LEFT(CONCAT(N'ESPERANDO: ARCHIVOS COPIANDOSE (', @cop, N')'), 400);   -- se toman en la siguiente vuelta
        ELSE
        BEGIN
            BEGIN TRY
                EXEC ops.sp_actualizacion_486 @fecha = @fecha, @hora_llegada = @hora, @id_corrida = @id OUTPUT;
                SET @resultado = CONCAT(N'ACTUALIZACION OK (corrida ', @id, N')');
            END TRY
            BEGIN CATCH
                SET @resultado = LEFT(CONCAT(N'ACTUALIZACION CON ERROR: ', ERROR_MESSAGE()), 400);   -- el detalle queda en ops.CORRIDA y ops.BITACORA; el DAT ya se revirtió solo
                SET @id = ISNULL(@id, (SELECT MAX(ID_CORRIDA) FROM ops.CORRIDA WHERE CLIENTE = @cliente AND PROCESO = 'ACT' AND FECHA_PROCESO = @fecha));
                EXEC ops.sp_job_bloquear 'ACTUALIZACION', @id, @resultado;
            END CATCH;
            IF @resultado NOT LIKE N'%CON ERROR%'
            BEGIN
                DECLARE @bloq BIT;
                EXEC ops.sp_job_revisar @desde, 'ACTUALIZACION', @bloq OUTPUT;
                IF @bloq = 1 SET @resultado = LEFT(CONCAT(@resultado, N' · CON ERROR: ', ops.fn_job_bloqueo()), 400);
            END;
        END;
    END;
    SELECT N'1 ACTUALIZACION' AS PASO, @resultado AS RESULTADO;
END;
GO

/* Paso 2 del job: cuadre de pagos contra CYBER (solo con la actualización del día OK) */
CREATE OR ALTER PROCEDURE ops.sp_paso_cuadre
    @fecha     DATE          = NULL,
    @resultado NVARCHAR(400) = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET @fecha = ISNULL(@fecha, CAST(GETDATE() AS DATE));
    IF ops.fn_job_bloqueo() IS NOT NULL
        SET @resultado = LEFT(ops.fn_job_bloqueo(), 400);
    ELSE IF NOT EXISTS (SELECT 1 FROM ops.CORRIDA WHERE CLIENTE = '486' AND PROCESO = 'ACT' AND FECHA_PROCESO = @fecha AND ESTATUS = 'OK')
        SET @resultado = N'SIN ACTUALIZACION OK DEL DIA';
    ELSE
        BEGIN TRY
            EXEC ops.sp_cuadre_automatico @fecha = @fecha, @resultado = @resultado OUTPUT;
        END TRY
        BEGIN CATCH
            SET @resultado = LEFT(CONCAT(N'CUADRE DE PAGOS CON ERROR: ', ERROR_MESSAGE()), 400);
        END CATCH;
    SELECT N'2 CUADRE DE PAGOS' AS PASO, @resultado AS RESULTADO;
END;
GO

/* Paso 3 del job: asignaciones. Solo con la actualización del día terminada OK (si no, la base se cargaría sobre un DAT
   a medias). Toma las bases que ninguna corrida ha cargado (ops.sp_bases_pendientes) y corre una asignación por fecha de
   base, de la más vieja a la más nueva, cada una con la fecha de su nombre: las cuentas quedan con la fecha en que llegó
   la base aunque se procese después. En cada corrida entra, por segmento, la base más vieja pendiente de esa fecha; si el
   mismo segmento trae otra base ese mismo día, va en la corrida siguiente. Una base atrasada (de otro día) manda hallazgo. */
CREATE OR ALTER PROCEDURE ops.sp_paso_asignacion
    @fecha     DATE          = NULL,
    @resultado NVARCHAR(2000) = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @cliente VARCHAR(10) = '486', @id INT, @hora TIME(0) = CAST(GETDATE() AS TIME(0)), @fb DATE, @k INT = 0,
            @r NVARCHAR(2000) = N'', @lista NVARCHAR(2000), @clave NVARCHAR(200), @ruta NVARCHAR(1000), @idarch INT, @err NVARCHAR(4000),
            @desde BIGINT, @bloq BIT, @cop NVARCHAR(1000), @min INT, @estable INT = ISNULL(TRY_CONVERT(INT, cfg.fn_param('486', 'ARCHIVO_MIN_ESTABLE')), 10);
    SET @fecha = ISNULL(@fecha, CAST(GETDATE() AS DATE));
    SET @resultado = ops.fn_job_bloqueo();
    IF @resultado IS NOT NULL
    BEGIN
        SELECT N'3 ASIGNACION' AS PASO, @resultado AS RESULTADO;
        RETURN;
    END;
    IF NOT EXISTS (SELECT 1 FROM ops.CORRIDA WHERE CLIENTE = @cliente AND PROCESO = 'ACT' AND FECHA_PROCESO = @fecha AND ESTATUS = 'OK')
    BEGIN
        SET @resultado = N'ESPERANDO LA ACTUALIZACION DEL DIA OK';
        SELECT N'3 ASIGNACION' AS PASO, @resultado AS RESULTADO;
        RETURN;
    END;
    IF EXISTS (SELECT 1 FROM ops.CORRIDA WHERE CLIENTE = @cliente AND ESTATUS = 'EN_PROCESO' AND PROCESO IN ('ASIG', 'ACT', 'RET', 'ETI'))
    BEGIN
        SET @resultado = N'HAY UNA CORRIDA EN PROCESO';
        SELECT N'3 ASIGNACION' AS PASO, @resultado AS RESULTADO;
        RETURN;
    END;
    CREATE TABLE #bases (ID_ARCHIVO INT, CODIGO VARCHAR(50), SEGMENTO2 VARCHAR(30), CARPETA NVARCHAR(400), ARCHIVO NVARCHAR(512),
                         FECHA_BASE DATE, FECHA_CARPETA DATE);
    WHILE @k < 10
    BEGIN
        TRUNCATE TABLE #bases;
        EXEC ops.sp_bases_pendientes @cliente = @cliente, @fecha = @fecha, @mostrar = 0;
        SET @fb = (SELECT MIN(FECHA_BASE) FROM #bases);
        IF @fb IS NULL BREAK;
        SET @k += 1;
        /* Por segmento, la base más vieja pendiente de esa fecha (si hay dos del mismo segmento, la segunda va en otra corrida) */
        SELECT b.ID_ARCHIVO, b.CARPETA + b.ARCHIVO AS RUTA, b.CODIGO, b.ARCHIVO INTO #elegidas
        FROM (SELECT *, ROW_NUMBER() OVER (PARTITION BY SEGMENTO2 ORDER BY FECHA_CARPETA, ARCHIVO) AS RN FROM #bases WHERE FECHA_BASE = @fb) b
        WHERE b.RN = 1;
        SELECT @lista = STRING_AGG(CAST(ARCHIVO AS NVARCHAR(MAX)), N', ') FROM #elegidas;
        /* Una base que todavía se está copiando no se toma: se espera a la siguiente vuelta (las de fechas siguientes también, por orden) */
        SET @cop = NULL;
        IF @estable > 0
        BEGIN
            DECLARE cc CURSOR LOCAL FAST_FORWARD FOR SELECT RUTA, ARCHIVO FROM #elegidas;
            OPEN cc; FETCH NEXT FROM cc INTO @ruta, @err;
            WHILE @@FETCH_STATUS = 0
            BEGIN
                SET @ruta = LEFT(@ruta, LEN(@ruta) - LEN(@err));
                EXEC ops.sp_archivo_minutos @ruta, @err, @min OUTPUT;
                IF @min < @estable SET @cop = LEFT(CONCAT(@cop + N', ', @err, N' (', @min, N' min)'), 1000);
                FETCH NEXT FROM cc INTO @ruta, @err;
            END;
            CLOSE cc; DEALLOCATE cc;
        END;
        IF @cop IS NOT NULL
        BEGIN
            SET @r += CONCAT(CASE WHEN @r <> N'' THEN N' | ' ELSE N'' END, N'ESPERANDO: BASE COPIANDOSE (', @cop, N')');
            DROP TABLE #elegidas;
            BREAK;
        END;
        SET @desde = ISNULL((SELECT MAX(ID) FROM ops.BITACORA), 0);
        EXEC sp_set_session_context N'BANBAJ_FORZAR', N'1';
        DECLARE ce CURSOR LOCAL FAST_FORWARD FOR SELECT ID_ARCHIVO, RUTA FROM #elegidas;
        OPEN ce; FETCH NEXT FROM ce INTO @idarch, @ruta;
        WHILE @@FETCH_STATUS = 0
        BEGIN
            SET @clave = CONCAT(N'BANBAJ_ARCH_', @idarch);
            EXEC sp_set_session_context @clave, @ruta;
            FETCH NEXT FROM ce INTO @idarch, @ruta;
        END;
        CLOSE ce; DEALLOCATE ce;
        SET @id = NULL;
        BEGIN TRY
            EXEC ops.sp_asignacion_486 @fecha = @fb, @hora_llegada = @hora, @id_corrida = @id OUTPUT;
            SET @r += CONCAT(CASE WHEN @r <> N'' THEN N' | ' ELSE N'' END, N'ASIGNACION OK (corrida ', @id, N', base del ', CONVERT(CHAR(10), @fb, 103), N': ', @lista, N')');
        END TRY
        BEGIN CATCH
            SET @err = ERROR_MESSAGE();
            SET @r += CONCAT(CASE WHEN @r <> N'' THEN N' | ' ELSE N'' END, N'ASIGNACION CON ERROR (base del ', CONVERT(CHAR(10), @fb, 103), N': ', @lista, N'): ', @err);
            SET @err = CONCAT(N'Asignación con error (base del ', CONVERT(CHAR(10), @fb, 103), N': ', @lista, N'): ', @err);
            EXEC ops.sp_job_bloquear 'ASIGNACION', @id, @err;
        END CATCH;
        IF @id IS NOT NULL
        BEGIN
            EXEC ops.sp_job_revisar @desde, 'ASIGNACION', @bloq OUTPUT;
            IF @bloq = 1 SET @r += N' · CON ERROR: ' + ops.fn_job_bloqueo();
        END;
        /* Limpia la sesión: lo elegido solo vale para esta corrida */
        EXEC sp_set_session_context N'BANBAJ_FORZAR', NULL;
        DECLARE cl CURSOR LOCAL FAST_FORWARD FOR SELECT ID_ARCHIVO FROM #elegidas;
        OPEN cl; FETCH NEXT FROM cl INTO @idarch;
        WHILE @@FETCH_STATUS = 0
        BEGIN
            SET @clave = CONCAT(N'BANBAJ_ARCH_', @idarch);
            EXEC sp_set_session_context @clave, NULL;
            FETCH NEXT FROM cl INTO @idarch;
        END;
        CLOSE cl; DEALLOCATE cl;
        /* Base de otro día: hallazgo, para que no pase en silencio */
        IF @fb < @fecha AND @id IS NOT NULL
        BEGIN
            SET @err = CONCAT(N'Se corrió una base atrasada (', @lista, N') con la fecha en que llegó: ', CONVERT(CHAR(10), @fb, 103),
                              N'. Las cuentas quedan con esa fecha de asignación.',
                              CASE WHEN EXISTS (SELECT 1 FROM ops.CORRIDA WHERE CLIENTE = @cliente AND PROCESO = 'ACT' AND ESTATUS = 'OK' AND FECHA_PROCESO > @fb)
                                   THEN N' Ya había una actualización más nueva: a las cuentas existentes no se les cambiaron los campos de la actualización (ASIG_CAMPOS_PROTEGIDOS_ATRASADA).' ELSE N'' END);
            BEGIN TRY
                EXEC mail.sp_hallazgo @id, N'Base maestra atrasada', @err, N'Revisar que sea la base correcta; si no, revertir la corrida con ops.sp_revertir_corrida.';
            END TRY
            BEGIN CATCH
            END CATCH;
        END;
        DROP TABLE #elegidas;
        IF @id IS NULL OR ops.fn_job_bloqueo() IS NOT NULL BREAK;   -- con error no se sigue con las demás: el job queda bloqueado hasta que se revise (ops.sp_liberar_job)
    END;
    SET @resultado = CASE WHEN @r = N'' THEN N'SIN BASES NUEVAS' ELSE LEFT(@r, 2000) END;
    SELECT N'3 ASIGNACION' AS PASO, @resultado AS RESULTADO;
END;
GO

/* Paso 4 del job: arribo de las asignaciones de hoy (también las de bases atrasadas que corrieron hoy) */
CREATE OR ALTER PROCEDURE ops.sp_paso_arribo
    @fecha     DATE          = NULL,
    @resultado NVARCHAR(400) = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @desde BIGINT = ISNULL((SELECT MAX(ID) FROM ops.BITACORA), 0), @bloq BIT;
    SET @fecha = ISNULL(@fecha, CAST(GETDATE() AS DATE));
    SET @resultado = LEFT(ops.fn_job_bloqueo(), 400);
    IF @resultado IS NOT NULL
    BEGIN
        SELECT N'4 ARRIBO' AS PASO, @resultado AS RESULTADO;
        RETURN;
    END;
    BEGIN TRY
        EXEC ops.sp_arribo_automatico @fecha = @fecha, @resultado = @resultado OUTPUT;
    END TRY
    BEGIN CATCH
        SET @resultado = LEFT(CONCAT(N'ARRIBO AUTOMATICO CON ERROR: ', ERROR_MESSAGE()), 400);
        EXEC ops.sp_job_bloquear 'ARRIBO', NULL, @resultado;
    END CATCH;
    /* Gescar que no se generaron, no se escribieron completos o no se avisaron: bloquea */
    EXEC ops.sp_job_revisar @desde, 'ARRIBO', @bloq OUTPUT;
    IF @bloq = 1 AND @resultado NOT LIKE N'%CON ERROR%'
        SET @resultado = LEFT(CONCAT(@resultado, N' · CON ERROR: ', ops.fn_job_bloqueo()), 400);
    SELECT N'4 ARRIBO' AS PASO, @resultado AS RESULTADO;
END;
GO

/* Paso 5 del job: correos que Database Mail no pudo mandar (p. ej. reiniciaron el servidor de correo). No los reenvía:
   manda un hallazgo una vez por correo fallido para que se reenvíen a mano con ops.sp_reenviar_correos.
   El hallazgo también puede fallar si el servidor sigue caído; queda en la bitácora de la corrida 0 de avisos. */
CREATE OR ALTER PROCEDURE ops.sp_paso_correos
    @resultado NVARCHAR(400) = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @n INT, @lista NVARCHAR(2000), @txt NVARCHAR(4000), @id INT;
    EXEC ops.sp_correos_fallidos @marcar = 1, @n = @n OUTPUT, @lista = @lista OUTPUT;
    IF @n = 0
        SET @resultado = N'SIN CORREOS FALLIDOS';
    ELSE
    BEGIN
        SET @id = (SELECT MAX(ID_CORRIDA) FROM ops.CORRIDA WHERE CLIENTE = '486');
        SET @txt = CONCAT(N'Database Mail no pudo mandar ', @n, N' correo(s): ', @lista);
        BEGIN TRY
            EXEC mail.sp_hallazgo @id, N'Correos sin enviar', @txt,
                 N'Cuando el servidor de correo esté bien: EXEC ops.sp_reenviar_correos; (reenvía los fallidos de hoy) o EXEC ops.sp_reenviar_correos @id_envio = <ID>;';
        END TRY
        BEGIN CATCH
        END CATCH;
        SET @resultado = LEFT(CONCAT(N'CORREOS FALLIDOS: ', @n), 400);
    END;
    /* De paso, que los respaldos y el job estén al día (sql/66; fuera del Agente lo vigila el Programador de tareas) */
    BEGIN TRY
        EXEC ops.sp_vigilar_job;
    END TRY
    BEGIN CATCH
    END CATCH;
    SELECT N'5 CORREOS' AS PASO, @resultado AS RESULTADO;
END;
GO

/* Los seis pasos en orden: para correr el día a mano o con el job de un solo paso */
CREATE OR ALTER PROCEDURE ops.sp_diario_486
    @fecha  DATE = NULL,
    @forzar BIT  = 0          -- 1 = corre aunque sea fin de semana
AS
BEGIN
    SET NOCOUNT ON;
    SET @fecha = ISNULL(@fecha, CAST(GETDATE() AS DATE));
    IF cfg.fn_es_fin_de_semana(@fecha) = 1 AND @forzar = 0
    BEGIN
        SELECT 'FIN DE SEMANA' AS RESULTADO;
        RETURN;
    END;
    EXEC ops.sp_paso_actualizacion @fecha = @fecha;
    EXEC ops.sp_paso_cuadre @fecha = @fecha;
    EXEC ops.sp_paso_asignacion @fecha = @fecha;
    EXEC ops.sp_paso_arribo @fecha = @fecha;
    EXEC ops.sp_paso_correos;
    EXEC ops.sp_paso_cierre @fecha = @fecha;
END;
GO
