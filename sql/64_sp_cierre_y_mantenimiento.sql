USE [BNABAJ_486];
GO
/* =====================================================================
   Banbaj · 64 Controles del segundo lote (diciembre 2026)
   ---------------------------------------------------------------------
   9.  Conciliación DAT contra CYBER (ops.sp_conciliar_cyber): cuentas
       activas del 486 en CYBER que no están en el DAT y al revés.
   10. Cierre del día (ops.sp_cierre_diario, paso 6 del job): correo con lo
       que llegó y corrió, conteos, pendientes, bloqueos, lo que se hizo a
       mano y por quién, los controles y la conciliación.
   11. Retención y prueba de restauración (ops.sp_mantenimiento, job semanal
       "Banbaj 486 mantenimiento"): depura lo viejo y revisa que el último
       respaldo del DAT se pueda restaurar y que la base tenga respaldo.
   ===================================================================== */

/* Espacio libre (GB) en la unidad de una ruta (D:\..., /var/...). NULL si no se puede saber. */
CREATE OR ALTER FUNCTION ops.fn_espacio_libre_gb (@ruta NVARCHAR(400))
RETURNS DECIMAL(18,1)
AS
BEGIN
    RETURN (SELECT TOP (1) CAST(free_space_in_bytes / 1073741824.0 AS DECIMAL(18,1))
            FROM sys.dm_os_enumerate_fixed_drives
            WHERE @ruta LIKE REPLACE(fixed_drive_path, N'[', N'[[]') + N'%'
            ORDER BY LEN(fixed_drive_path) DESC);
END;
GO

/* ---------- 9. Conciliación DAT contra CYBER ---------- */
IF OBJECT_ID('ops.CONCILIACION') IS NULL
CREATE TABLE ops.CONCILIACION (
    ID         BIGINT IDENTITY(1,1) NOT NULL CONSTRAINT PK_CONCILIACION PRIMARY KEY,
    FECHA      DATE           NOT NULL,
    TIPO       VARCHAR(12)    NOT NULL,     -- SOLO_CYBER / SOLO_DAT / PENDIENTE
    CUENTA2    NVARCHAR(28)   NOT NULL,
    RIESGO     VARCHAR(35)    NULL,
    SEGMENTO2  VARCHAR(20)    NULL,
    MOTIVO     NVARCHAR(200)  NULL,
    INDEX IX_CONCILIACION_FECHA (FECHA, TIPO)
);
GO
IF OBJECT_ID('ops.CONCILIACION_RESUMEN') IS NULL
CREATE TABLE ops.CONCILIACION_RESUMEN (
    FECHA       DATE           NOT NULL CONSTRAINT PK_CONCILIACION_RESUMEN PRIMARY KEY,
    HORA        DATETIME2(0)   NOT NULL CONSTRAINT DF_CONCILIACION_RESUMEN_HORA DEFAULT SYSDATETIME(),
    DAT         INT            NULL,
    CYBER       INT            NULL,
    SOLO_CYBER  INT            NULL,
    SOLO_DAT    INT            NULL,
    PENDIENTES  INT            NULL,
    RESULTADO   NVARCHAR(400)  NOT NULL
);
GO
/* Compara las cuentas activas del 486 en CYBER (DELQMST sin DMSTATUS) con las del DAT (CUENTA2).
     SOLO_CYBER  activa en CYBER y no está en el DAT (retirada en Banbaj y no en CYBER, o ajena)
     SOLO_DAT    en el DAT y no activa en CYBER (no subió, se retiró en CYBER o se dio de baja allá)
     PENDIENTE   en el DAT y no en CYBER, pero es de una asignación cuyos saldos todavía no suben: no es diferencia
   @sin_bajar = 1 usa lo que ya está en stg.CYBER_DELQMST_ACT (pruebas o justo después del arribo). */
CREATE OR ALTER PROCEDURE ops.sp_conciliar_cyber
    @fecha     DATE = NULL,
    @sin_bajar BIT  = 0,
    @avisar    BIT  = 1,
    @resultado NVARCHAR(400) = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @cliente VARCHAR(10) = '486', @c INT, @dat INT, @cyb INT, @sc INT, @sd INT, @pe INT, @msg NVARCHAR(4000), @tabla NVARCHAR(MAX);
    SET @fecha = ISNULL(@fecha, CAST(GETDATE() AS DATE));
    SET @c = ISNULL((SELECT MAX(ID_CORRIDA) FROM ops.CORRIDA WHERE CLIENTE = @cliente), 0);
    IF @sin_bajar = 0
    BEGIN TRY
        EXEC ops.sp_arribo_bajar @cliente = @cliente, @telefonos = 0;
    END TRY
    BEGIN CATCH
        SET @resultado = LEFT(CONCAT(N'NO SE PUDO CONCILIAR: ', ERROR_MESSAGE()), 400);
        DELETE FROM ops.CONCILIACION_RESUMEN WHERE FECHA = @fecha;
        INSERT INTO ops.CONCILIACION_RESUMEN (FECHA, RESULTADO) VALUES (@fecha, @resultado);
        IF @c > 0 EXEC ops.sp_log @c, 'CONCILIACION CYBER', 'AVISO', NULL, @resultado;
        RETURN;
    END CATCH;

    SELECT DISTINCT LTRIM(RTRIM(CUENTA)) AS CUENTA2 INTO #cyb FROM stg.CYBER_DELQMST_ACT WHERE NULLIF(LTRIM(RTRIM(CUENTA)), N'') IS NOT NULL;
    /* Asignaciones con saldos todavía sin subir: sus cuentas nuevas aún no están en CYBER */
    SELECT DISTINCT p.CUENTA INTO #pend
    FROM ops.ARRIBO_PENDIENTE p JOIN ops.CORRIDA c ON c.ID_CORRIDA = p.ID_CORRIDA
    WHERE p.TIPO = 'CUENTA' AND c.ESTATUS = 'OK' AND c.INICIO >= DATEADD(DAY, -10, @fecha)
      AND NOT EXISTS (SELECT 1 FROM ops.BITACORA b WHERE b.ID_CORRIDA = c.ID_CORRIDA AND b.PASO IN ('ARRIBO SALDOS', 'ARRIBO FIN') AND b.ESTATUS = 'OK');

    DELETE FROM ops.CONCILIACION WHERE FECHA = @fecha;
    INSERT INTO ops.CONCILIACION (FECHA, TIPO, CUENTA2, RIESGO, SEGMENTO2, MOTIVO)
    SELECT @fecha, 'SOLO_CYBER', y.CUENTA2, h.CUENTA, h.SEGMENTO2,
           CASE WHEN h.CUENTA IS NOT NULL THEN CONCAT(N'Retirada en Banbaj el ', CONVERT(CHAR(10), h.FE_BAJA, 103), N' (corrida ', h.ID_CORRIDA_BAJA, N'); sigue activa en CYBER')
                ELSE N'No está en Banbaj' END
    FROM #cyb y
    OUTER APPLY (SELECT TOP (1) f.CUENTA, f.SEGMENTO2, f.FE_BAJA, f.ID_CORRIDA_BAJA FROM dat.HISTORIA_FOLIO f
                 WHERE f.CLIENTE = @cliente AND f.CUENTA2 = y.CUENTA2 ORDER BY f.ID DESC) h
    WHERE NOT EXISTS (SELECT 1 FROM dat.DAT_486 d WHERE d.CUENTA2 = y.CUENTA2);
    INSERT INTO ops.CONCILIACION (FECHA, TIPO, CUENTA2, RIESGO, SEGMENTO2, MOTIVO)
    SELECT @fecha, CASE WHEN p.CUENTA IS NOT NULL THEN 'PENDIENTE' ELSE 'SOLO_DAT' END, d.CUENTA2, d.RIESGO, d.SEGMENTO2,
           CASE WHEN p.CUENTA IS NOT NULL THEN N'Asignación con saldos sin subir' ELSE N'No está activa en CYBER' END
    FROM dat.DAT_486 d
    LEFT JOIN #pend p ON p.CUENTA = d.CUENTA2
    WHERE d.CLIENTE = @cliente AND d.CUENTA2 IS NOT NULL AND NOT EXISTS (SELECT 1 FROM #cyb y WHERE y.CUENTA2 = d.CUENTA2);

    SELECT @dat = (SELECT COUNT(*) FROM dat.DAT_486 WHERE CLIENTE = @cliente), @cyb = (SELECT COUNT(*) FROM #cyb),
           @sc = (SELECT COUNT(*) FROM ops.CONCILIACION WHERE FECHA = @fecha AND TIPO = 'SOLO_CYBER'),
           @sd = (SELECT COUNT(*) FROM ops.CONCILIACION WHERE FECHA = @fecha AND TIPO = 'SOLO_DAT'),
           @pe = (SELECT COUNT(*) FROM ops.CONCILIACION WHERE FECHA = @fecha AND TIPO = 'PENDIENTE');
    SET @resultado = CASE WHEN @sc + @sd = 0 THEN CONCAT(N'CONCILIADO: DAT ', @dat, N' · CYBER ', @cyb, CASE WHEN @pe > 0 THEN CONCAT(N' · ', @pe, N' por subir') ELSE N'' END)
                          ELSE CONCAT(N'DIFERENCIAS: ', @sc, N' activas en CYBER que no están en el DAT · ', @sd, N' del DAT que no están activas en CYBER',
                                      N' (DAT ', @dat, N' · CYBER ', @cyb, CASE WHEN @pe > 0 THEN CONCAT(N' · ', @pe, N' por subir') ELSE N'' END, N')') END;
    DELETE FROM ops.CONCILIACION_RESUMEN WHERE FECHA = @fecha;
    INSERT INTO ops.CONCILIACION_RESUMEN (FECHA, DAT, CYBER, SOLO_CYBER, SOLO_DAT, PENDIENTES, RESULTADO) VALUES (@fecha, @dat, @cyb, @sc, @sd, @pe, @resultado);
    IF @c > 0
    BEGIN
        DECLARE @est VARCHAR(10) = CASE WHEN @sc + @sd = 0 THEN 'OK' ELSE 'AVISO' END, @nd INT = @sc + @sd;
        EXEC ops.sp_log @c, 'CONCILIACION CYBER', @est, @nd, @resultado;
    END;
    IF @sc + @sd > 0 AND @avisar = 1 AND @c > 0
    BEGIN
        SET @tabla = (SELECT TOP (30) CASE TIPO WHEN 'SOLO_CYBER' THEN N'Activa en CYBER, no en el DAT' ELSE N'En el DAT, no activa en CYBER' END AS [Diferencia],
                             CUENTA2 AS [Cuenta CYBER], ISNULL(SEGMENTO2, N'') AS [Segmento], ISNULL(MOTIVO, N'') AS [Motivo]
                      FROM ops.CONCILIACION WHERE FECHA = @fecha AND TIPO IN ('SOLO_CYBER', 'SOLO_DAT') ORDER BY TIPO, CUENTA2 FOR JSON PATH);
        SET @msg = CONCAT(@resultado, N'. Se muestran hasta 30; todas en ops.CONCILIACION.');
        BEGIN TRY
            EXEC mail.sp_hallazgo @c, N'Conciliación DAT contra CYBER con diferencias', @msg,
                 N'Revisar cada cuenta: una retirada en Banbaj que sigue activa en CYBER necesita el RETIRO; una del DAT que no está en CYBER, subir su SCBSDOS o retirarla. Lista completa: SELECT * FROM ops.CONCILIACION WHERE FECHA = CAST(GETDATE() AS DATE);', @tabla;
        END TRY
        BEGIN CATCH
        END CATCH;
    END;
END;
GO

/* ---------- 10. Cierre del día ---------- */
IF OBJECT_ID('ops.CIERRE_DIARIO') IS NULL
CREATE TABLE ops.CIERRE_DIARIO (
    FECHA      DATE           NOT NULL CONSTRAINT PK_CIERRE_DIARIO PRIMARY KEY,
    HORA       DATETIME2(0)   NOT NULL CONSTRAINT DF_CIERRE_DIARIO_HORA DEFAULT SYSDATETIME(),
    RESUMEN    NVARCHAR(1000) NOT NULL,
    USUARIO    NVARCHAR(128)  NOT NULL CONSTRAINT DF_CIERRE_DIARIO_USR DEFAULT ORIGINAL_LOGIN()
);
GO
/* Resumen del día al equipo (CIERRE_DIARIO_486): una vez por día. @forzar = 1 lo vuelve a mandar. */
CREATE OR ALTER PROCEDURE ops.sp_cierre_diario
    @fecha       DATE = NULL,
    @forzar      BIT  = 0,
    @conciliar   BIT  = 1,
    @solo_prueba BIT  = 0,
    @resultado   NVARCHAR(400) = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @cliente VARCHAR(10) = '486', @c INT, @t_corr NVARCHAR(MAX), @t_pend NVARCHAR(MAX), @t_bloq NVARCHAR(MAX), @t_man NVARCHAR(MAX),
            @t_err NVARCHAR(MAX), @t_ctl NVARCHAR(MAX), @conc NVARCHAR(400), @json NVARCHAR(MAX), @resumen NVARCHAR(1000),
            @n_corr INT, @n_err INT, @n_bloq INT, @n_man INT, @n_pend INT, @fallidos INT;
    SET @fecha = ISNULL(@fecha, CAST(GETDATE() AS DATE));
    IF @forzar = 0 AND @solo_prueba = 0 AND EXISTS (SELECT 1 FROM ops.CIERRE_DIARIO WHERE FECHA = @fecha)
    BEGIN
        SET @resultado = N'CIERRE YA ENVIADO';
        RETURN;
    END;
    SET @c = ISNULL((SELECT MAX(ID_CORRIDA) FROM ops.CORRIDA WHERE CLIENTE = @cliente), 0);

    /* Corridas del día (también las de bases atrasadas que corrieron hoy) */
    SELECT c.ID_CORRIDA, c.PROCESO, c.FECHA_PROCESO, c.ESTATUS, c.ORIGEN, c.USUARIO, c.INICIO, c.FIN
    INTO #corr
    FROM ops.CORRIDA c
    WHERE c.CLIENTE = @cliente AND c.PROCESO IN ('ACT', 'ASIG', 'RET', 'ETI')
      AND (c.FECHA_PROCESO = @fecha OR CAST(c.INICIO AS DATE) = @fecha);
    SET @n_corr = (SELECT COUNT(*) FROM #corr);
    SET @t_corr = (SELECT CAST(c.ID_CORRIDA AS NVARCHAR(12)) AS [Corrida], c.PROCESO AS [Proceso],
                          CONVERT(CHAR(10), c.FECHA_PROCESO, 103) AS [Fecha], c.ESTATUS AS [Estatus],
                          CONCAT(ISNULL(c.ORIGEN, N''), CASE WHEN c.ORIGEN = 'MANUAL' THEN N' · ' + ISNULL(c.USUARIO, N'') ELSE N'' END) AS [Cómo],
                          CONCAT(CONVERT(CHAR(5), c.INICIO, 108), N'–', ISNULL(CONVERT(CHAR(5), c.FIN, 108), N'…')) AS [Hora],
                          ISNULL((SELECT STRING_AGG(CAST(CONCAT(a.CODIGO, N' ', ISNULL(CAST(a.LEIDOS AS NVARCHAR(12)), N''), CASE WHEN a.ESTATUS <> 'CARGADO' THEN N' ' + a.ESTATUS ELSE N'' END) AS NVARCHAR(MAX)), N', ')
                                  FROM ops.ARCHIVO_CARGADO a WHERE a.ID_CORRIDA = c.ID_CORRIDA AND a.ESTATUS <> 'NO_RECIBIDO'), N'—') AS [Archivos (renglones)],
                          CASE c.PROCESO
                               WHEN 'ASIG' THEN CONCAT(N'DAT ', ISNULL((SELECT TOP (1) CAST(REGISTROS AS NVARCHAR(12)) FROM ops.BITACORA WHERE ID_CORRIDA = c.ID_CORRIDA AND PASO = 'CUADRE CORRIDA' ORDER BY ID DESC), N'—'),
                                                       N' · nuevas ', (SELECT COUNT(*) FROM dat.HISTORIA_FOLIO h WHERE h.ID_CORRIDA_ALTA = c.ID_CORRIDA AND h.SUB_CTE = 'NVA'),
                                                       N' · reasignadas ', (SELECT COUNT(*) FROM dat.HISTORIA_FOLIO h WHERE h.ID_CORRIDA_ALTA = c.ID_CORRIDA AND h.SUB_CTE = 'REA'),
                                                       N' · devoluciones ', (SELECT COUNT(*) FROM ops.DEVOLUCION v WHERE v.ID_CORRIDA = c.ID_CORRIDA),
                                                       N' · rechazos ', (SELECT COUNT(*) FROM ops.RECHAZO r WHERE r.ID_CORRIDA = c.ID_CORRIDA))
                               WHEN 'ACT' THEN CONCAT(N'saldos ', ISNULL((SELECT TOP (1) CAST(REGISTROS AS NVARCHAR(12)) FROM ops.BITACORA WHERE ID_CORRIDA = c.ID_CORRIDA AND PASO = 'ACT APLICAR' AND ESTATUS = 'OK' ORDER BY ID DESC), N'0'),
                                                      N' · pagos ', (SELECT COUNT(*) FROM ops.SALIDA_LINEA s WHERE s.ID_CORRIDA = c.ID_CORRIDA AND s.ARCHIVO = 'SCBPAG'),
                                                      N' · devoluciones ', (SELECT COUNT(*) FROM ops.DEVOLUCION v WHERE v.ID_CORRIDA = c.ID_CORRIDA),
                                                      N' · rechazos ', (SELECT COUNT(*) FROM ops.RECHAZO r WHERE r.ID_CORRIDA = c.ID_CORRIDA))
                               ELSE CONCAT(N'rechazos ', (SELECT COUNT(*) FROM ops.RECHAZO r WHERE r.ID_CORRIDA = c.ID_CORRIDA)) END AS [Conteos]
                   FROM #corr c ORDER BY c.ID_CORRIDA FOR JSON PATH);

    /* Pendientes: arribo de cada asignación OK, cuadre de pagos y verificación en CYBER de la actualización */
    SELECT x.ID_CORRIDA, x.QUE INTO #pend
    FROM (SELECT c.ID_CORRIDA, CONCAT_WS(N', ',
                     CASE WHEN NOT EXISTS (SELECT 1 FROM ops.BITACORA b WHERE b.ID_CORRIDA = c.ID_CORRIDA AND b.PASO = 'ARRIBO SALDOS' AND b.ESTATUS = 'OK') THEN N'subir el SCBSDOS' END,
                     CASE WHEN NOT EXISTS (SELECT 1 FROM ops.BITACORA b WHERE b.ID_CORRIDA = c.ID_CORRIDA AND b.PASO = 'ARRIBO SCBTEL' AND b.ESTATUS = 'OK') THEN N'subir el SCBTEL' END,
                     CASE WHEN NOT EXISTS (SELECT 1 FROM ops.BITACORA b WHERE b.ID_CORRIDA = c.ID_CORRIDA AND b.PASO = 'CONFIRMACION AUTOMATICA' AND b.ESTATUS = 'OK') THEN N'confirmación de la asignación' END) AS QUE
          FROM #corr c WHERE c.PROCESO = 'ASIG' AND c.ESTATUS = 'OK'
          UNION ALL
          SELECT c.ID_CORRIDA, CONCAT_WS(N', ',
                     CASE WHEN (SELECT TOP (1) b.ESTATUS FROM ops.BITACORA b WHERE b.ID_CORRIDA = c.ID_CORRIDA AND b.PASO = 'CUADRE AUTOMATICO' ORDER BY b.ID DESC) = 'AVISO'
                          THEN N'pagos que no subieron a CYBER' END,
                     CASE WHEN (SELECT TOP (1) b.ESTATUS FROM ops.BITACORA b WHERE b.ID_CORRIDA = c.ID_CORRIDA AND b.PASO = 'CYBER VERIFICADO' ORDER BY b.ID DESC) = 'AVISO'
                          THEN N'scripts sin aplicar en CYBER' END,
                     CASE WHEN EXISTS (SELECT 1 FROM ops.BITACORA b WHERE b.ID_CORRIDA = c.ID_CORRIDA AND b.PASO LIKE 'ACT CYBER %' AND b.ESTATUS = 'ERROR')
                               AND NOT EXISTS (SELECT 1 FROM ops.BITACORA b WHERE b.ID_CORRIDA = c.ID_CORRIDA AND b.PASO = 'CYBER VERIFICADO' AND b.ESTATUS = 'OK')
                          THEN N'scripts de la actualización con error en CYBER' END) AS QUE
          FROM #corr c WHERE c.PROCESO = 'ACT' AND c.ESTATUS = 'OK'
          UNION ALL
          SELECT c.ID_CORRIDA, CONCAT(N'corrida en ', c.ESTATUS, N': revisar y volver a correr a mano') FROM #corr c WHERE c.ESTATUS IN ('ERROR', 'EN_PROCESO')) x
    WHERE NULLIF(x.QUE, N'') IS NOT NULL;
    SET @n_pend = (SELECT COUNT(*) FROM #pend);
    SET @t_pend = (SELECT CAST(p.ID_CORRIDA AS NVARCHAR(12)) AS [Corrida], c.PROCESO AS [Proceso], p.QUE AS [Pendiente]
                   FROM #pend p JOIN #corr c ON c.ID_CORRIDA = p.ID_CORRIDA ORDER BY p.ID_CORRIDA FOR JSON PATH);

    /* Bloqueos del job del día y si sigue bloqueado */
    SELECT @n_bloq = COUNT(*) FROM ops.JOB_BLOQUEO WHERE CAST(FECHA AS DATE) = @fecha OR CAST(FE_LIBERADO AS DATE) = @fecha OR ACTIVO = 1;
    SET @t_bloq = (SELECT CONVERT(CHAR(16), FECHA, 120) AS [Desde], PASO AS [Paso], LEFT(MOTIVO, 300) AS [Motivo],
                          CASE WHEN ACTIVO = 1 THEN N'SIGUE BLOQUEADO' ELSE CONCAT(N'Liberado ', CONVERT(CHAR(16), FE_LIBERADO, 120), N' por ', LIBERADO_POR, N': ', MOTIVO_LIBERA) END AS [Liberación]
                   FROM ops.JOB_BLOQUEO WHERE CAST(FECHA AS DATE) = @fecha OR CAST(FE_LIBERADO AS DATE) = @fecha OR ACTIVO = 1
                   ORDER BY ID FOR JSON PATH);

    /* Lo que se hizo a mano y por quién */
    SELECT b.USUARIO, b.PASO, COUNT(*) AS VECES, MIN(b.FECHA) AS DESDE INTO #man
    FROM ops.BITACORA b WHERE b.ORIGEN = 'MANUAL' AND CAST(b.FECHA AS DATE) = @fecha AND b.PASO NOT IN ('HALLAZGO')
    GROUP BY b.USUARIO, b.PASO;
    SET @n_man = (SELECT COUNT(DISTINCT USUARIO) FROM #man);
    SET @t_man = (SELECT TOP (40) ISNULL(USUARIO, N'') AS [Usuario], PASO AS [Paso], CAST(VECES AS NVARCHAR(12)) AS [Veces], CONVERT(CHAR(5), DESDE, 108) AS [Desde]
                  FROM #man ORDER BY USUARIO, DESDE FOR JSON PATH);

    /* Errores y avisos del día */
    SELECT b.PASO, b.ESTATUS, COUNT(*) AS VECES, MAX(b.ID) AS ULT INTO #err
    FROM ops.BITACORA b WHERE CAST(b.FECHA AS DATE) = @fecha AND b.ESTATUS IN ('ERROR', 'AVISO') AND b.PASO NOT IN ('HALLAZGO')
    GROUP BY b.PASO, b.ESTATUS;
    SET @n_err = ISNULL((SELECT SUM(VECES) FROM #err WHERE ESTATUS = 'ERROR'), 0);
    SET @t_err = (SELECT TOP (30) e.ESTATUS AS [Estatus], e.PASO AS [Paso], CAST(e.VECES AS NVARCHAR(12)) AS [Veces],
                         LEFT(ISNULL((SELECT b.MENSAJE FROM ops.BITACORA b WHERE b.ID = e.ULT), N''), 250) AS [Último mensaje]
                  FROM #err e ORDER BY CASE e.ESTATUS WHEN 'ERROR' THEN 0 ELSE 1 END, e.VECES DESC FOR JSON PATH);

    /* Controles: conciliación, cambios de parámetros, cambios a mano en el DAT, correos fallidos */
    IF @conciliar = 1
        EXEC ops.sp_conciliar_cyber @fecha = @fecha, @resultado = @conc OUTPUT;
    ELSE
        SET @conc = (SELECT RESULTADO FROM ops.CONCILIACION_RESUMEN WHERE FECHA = @fecha);
    EXEC ops.sp_correos_fallidos @desde = NULL, @marcar = 0, @n = @fallidos OUTPUT;
    SET @t_ctl = (SELECT v.C AS [Control], v.R AS [Resultado] FROM (VALUES
        (1, N'Conciliación DAT contra CYBER', ISNULL(@conc, N'No corrió')),
        (2, N'Cuadre de conteos de asignaciones', CONCAT((SELECT COUNT(*) FROM ops.BITACORA b JOIN #corr c ON c.ID_CORRIDA = b.ID_CORRIDA WHERE b.PASO = 'CUADRE CORRIDA' AND b.ESTATUS = 'OK'), N' OK · ',
                                                        (SELECT COUNT(*) FROM ops.BITACORA b JOIN #corr c ON c.ID_CORRIDA = b.ID_CORRIDA WHERE b.PASO = 'CUADRE CORRIDA' AND b.ESTATUS = 'ERROR'), N' con error')),
        (3, N'Archivos recontados en disco', CONCAT((SELECT COUNT(*) FROM ops.BITACORA b JOIN #corr c ON c.ID_CORRIDA = b.ID_CORRIDA WHERE b.PASO = 'ARCHIVO VERIFICADO' AND b.ESTATUS = 'OK'), N' OK · ',
                                                   (SELECT COUNT(*) FROM ops.BITACORA b JOIN #corr c ON c.ID_CORRIDA = b.ID_CORRIDA WHERE b.PASO = 'ARCHIVO VERIFICADO' AND b.ESTATUS = 'ERROR'), N' con error')),
        (4, N'Verificación en CYBER', CONCAT((SELECT COUNT(*) FROM ops.BITACORA b JOIN #corr c ON c.ID_CORRIDA = b.ID_CORRIDA WHERE b.PASO = 'CYBER VERIFICADO' AND b.ESTATUS = 'OK'), N' OK · ',
                                            (SELECT COUNT(*) FROM ops.BITACORA b JOIN #corr c ON c.ID_CORRIDA = b.ID_CORRIDA WHERE b.PASO = 'CYBER VERIFICADO' AND b.ESTATUS = 'AVISO'), N' sin aplicar')),
        (6, N'Cambios de parámetros', ISNULL((SELECT STRING_AGG(CAST(CONCAT(h.CLAVE, N' ', ISNULL(h.ANTES, N'∅'), N' → ', ISNULL(h.DESPUES, N'∅'), N' (', h.USUARIO, N')') AS NVARCHAR(MAX)), N'; ')
                                               FROM cfg.PARAMETRO_HISTORIAL h WHERE CAST(h.FECHA AS DATE) = @fecha), N'Ninguno')),
        (7, N'Cambios a mano en el DAT', ISNULL((SELECT STRING_AGG(CAST(CONCAT(x.OPERACION, N' ', x.FILAS, N' filas (', ISNULL(x.COLUMNAS, N'—'), N') por ', x.USUARIO) AS NVARCHAR(MAX)), N'; ')
                                                  FROM ops.DAT_CAMBIO_DIRECTO x WHERE CAST(x.FECHA AS DATE) = @fecha), N'Ninguno')),
        (8, N'Correos que no salieron hoy', CAST(ISNULL(@fallidos, 0) AS NVARCHAR(12)))) v(O, C, R) ORDER BY v.O FOR JSON PATH);

    SET @resumen = CONCAT(@n_corr, N' corridas · ', @n_err, N' errores · ', @n_pend, N' con pendientes · ',
                          CASE WHEN EXISTS (SELECT 1 FROM ops.JOB_BLOQUEO WHERE ACTIVO = 1) THEN N'JOB BLOQUEADO' ELSE CONCAT(@n_bloq, N' bloqueos') END,
                          N' · ', @n_man, N' usuarios corrieron algo a mano · ', ISNULL(@conc, N'sin conciliación'));
    SET @json = (SELECT CONVERT(CHAR(10), @fecha, 103) AS DIA, @resumen AS RESUMEN,
                        ISNULL(mail.fn_tabla_html(@t_corr), N'') AS HTML_CORRIDAS, CASE WHEN @t_corr IS NULL THEN N'<p>No corrió nada.</p>' ELSE N'' END AS HTML_SIN_CORRIDAS,
                        CASE WHEN @t_pend IS NULL THEN N'<p>Nada pendiente.</p>' ELSE mail.fn_tabla_html(@t_pend) END AS HTML_PENDIENTES,
                        CASE WHEN @t_bloq IS NULL THEN N'<p>Sin bloqueos.</p>' ELSE mail.fn_tabla_html(@t_bloq) END AS HTML_BLOQUEOS,
                        CASE WHEN @t_man IS NULL THEN N'<p>Nada se corrió a mano.</p>' ELSE mail.fn_tabla_html(@t_man) END AS HTML_MANUAL,
                        CASE WHEN @t_err IS NULL THEN N'<p>Sin errores ni avisos.</p>' ELSE mail.fn_tabla_html(@t_err) END AS HTML_ERRORES,
                        ISNULL(mail.fn_tabla_html(@t_ctl), N'') AS HTML_CONTROLES
                 FOR JSON PATH, WITHOUT_ARRAY_WRAPPER);
    EXEC mail.sp_enviar @plantilla = 'CIERRE_DIARIO_486', @id_corrida = @c, @valores = @json, @solo_prueba = @solo_prueba;
    IF @solo_prueba = 0
    BEGIN
        DELETE FROM ops.CIERRE_DIARIO WHERE FECHA = @fecha;
        INSERT INTO ops.CIERRE_DIARIO (FECHA, RESUMEN) VALUES (@fecha, LEFT(@resumen, 1000));
        IF @c > 0 EXEC ops.sp_log @c, 'CIERRE DIARIO', 'OK', @n_corr, @resumen;
    END;
    SET @resultado = LEFT(CONCAT(N'CIERRE ENVIADO: ', @resumen), 400);
END;
GO

/* Paso 6 del job: a partir de CIERRE_DIARIO_HORA manda el cierre del día (una vez). Corre aunque el job esté bloqueado. */
CREATE OR ALTER PROCEDURE ops.sp_paso_cierre
    @fecha     DATE = NULL,
    @hora      TIME(0) = NULL,          -- pruebas: hora "actual"
    @resultado NVARCHAR(400) = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @desde TIME(0) = ISNULL(TRY_CONVERT(TIME(0), cfg.fn_param('486', 'CIERRE_DIARIO_HORA')), '21:30');
    SET @fecha = ISNULL(@fecha, CAST(GETDATE() AS DATE));
    SET @hora = ISNULL(@hora, CAST(GETDATE() AS TIME(0)));
    IF ISNULL(cfg.fn_param('486', 'CIERRE_DIARIO'), '1') <> '1'
        SET @resultado = N'CIERRE APAGADO';
    ELSE IF @hora < @desde
        SET @resultado = CONCAT(N'CIERRE A LAS ', CONVERT(CHAR(5), @desde, 108));
    ELSE IF EXISTS (SELECT 1 FROM ops.CIERRE_DIARIO WHERE FECHA = @fecha)
        SET @resultado = N'CIERRE YA ENVIADO';
    ELSE
        BEGIN TRY
            EXEC ops.sp_cierre_diario @fecha = @fecha, @resultado = @resultado OUTPUT;
        END TRY
        BEGIN CATCH
            SET @resultado = LEFT(CONCAT(N'CIERRE DEL DIA CON ERROR: ', ERROR_MESSAGE()), 400);
        END CATCH;
    SELECT N'6 CIERRE' AS PASO, @resultado AS RESULTADO;
END;
GO

/* ---------- 11. Retención y prueba de restauración ---------- */
IF OBJECT_ID('ops.MANTENIMIENTO') IS NULL
CREATE TABLE ops.MANTENIMIENTO (
    ID         INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_MANTENIMIENTO PRIMARY KEY,
    FECHA      DATETIME2(0)   NOT NULL CONSTRAINT DF_MANTENIMIENTO_FE DEFAULT SYSDATETIME(),
    REVISION   NVARCHAR(100)  NOT NULL,
    RESULTADO  VARCHAR(10)    NOT NULL,     -- OK / FALLA / AVISO / BORRADO / A BORRAR
    DETALLE    NVARCHAR(1000) NULL,
    USUARIO    NVARCHAR(128)  NOT NULL CONSTRAINT DF_MANTENIMIENTO_USR DEFAULT ORIGINAL_LOGIN()
);
GO
/* Prueba de restauración del último respaldo del DAT (sin tocar el DAT): se arma una copia en una tabla temporal con la
   estructura actual del DAT y se revisa que traiga los renglones del control, que no le falten columnas, que RIESGO no
   venga vacío ni repetido y que CUENTA2 no se repita. Además revisa que la base tenga un respaldo completo reciente y lo
   restaura de verdad en una base temporal (RESPALDO_BD_PROBAR_RESTAURA), con DBCC CHECKDB, y la borra. */
CREATE OR ALTER PROCEDURE ops.sp_probar_restauracion
    @fallas INT = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @id INT, @reg INT, @folio INT, @n INT, @faltan NVARCHAR(MAX), @cols NVARCHAR(MAX), @sql NVARCHAR(MAX), @vac INT, @rep INT, @rep2 INT,
            @dias INT = ISNULL(TRY_CONVERT(INT, cfg.fn_param('486', 'RESPALDO_BD_MAX_DIAS')), 7), @ult DATETIME, @det NVARCHAR(1000);
    SET @fallas = 0;
    CREATE TABLE #rev (O INT, REVISION NVARCHAR(100), RESULTADO VARCHAR(10), DETALLE NVARCHAR(1000));
    SELECT TOP (1) @id = ID_CORRIDA, @reg = REGISTROS, @folio = ULTIMO_FOLIO FROM ops.RESPALDO_CONTROL WHERE CLIENTE = '486' ORDER BY ID_CORRIDA DESC;
    IF @id IS NULL
        INSERT INTO #rev VALUES (1, N'Respaldo del DAT', 'FALLA', N'No hay respaldos del DAT (ops.RESPALDO_CONTROL vacío).');
    ELSE
    BEGIN
        /* Columnas del DAT que el respaldo no tiene (el retroceso las dejaría vacías) */
        SELECT @faltan = STRING_AGG(CAST(d.name AS NVARCHAR(MAX)), N', ')
        FROM sys.columns d WHERE d.object_id = OBJECT_ID('dat.DAT_486')
          AND NOT EXISTS (SELECT 1 FROM sys.columns r WHERE r.object_id = OBJECT_ID('ops.RESPALDO_DAT_486') AND r.name = d.name);
        SELECT @cols = STRING_AGG(CAST(QUOTENAME(d.name) AS NVARCHAR(MAX)), N', ') WITHIN GROUP (ORDER BY d.column_id)
        FROM sys.columns d WHERE d.object_id = OBJECT_ID('dat.DAT_486') AND d.is_computed = 0 AND d.is_identity = 0
          AND EXISTS (SELECT 1 FROM sys.columns r WHERE r.object_id = OBJECT_ID('ops.RESPALDO_DAT_486') AND r.name = d.name);
        SELECT TOP (0) * INTO #r FROM dat.DAT_486;
        BEGIN TRY
            SET @sql = N'INSERT INTO #r (' + @cols + N') SELECT ' + @cols + N' FROM ops.RESPALDO_DAT_486 WHERE ID_CORRIDA_RESPALDO = @id; SET @n = @@ROWCOUNT;';
            EXEC sp_executesql @sql, N'@id INT, @n INT OUTPUT', @id = @id, @n = @n OUTPUT;
            SELECT @vac = SUM(CASE WHEN NULLIF(LTRIM(RTRIM(RIESGO)), '') IS NULL THEN 1 ELSE 0 END) FROM #r;
            SELECT @rep = COUNT(*) FROM (SELECT RIESGO FROM #r GROUP BY RIESGO HAVING COUNT(*) > 1) x;
            SELECT @rep2 = COUNT(*) FROM (SELECT CUENTA2 FROM #r WHERE CUENTA2 IS NOT NULL GROUP BY CUENTA2 HAVING COUNT(*) > 1) x;
            SET @det = CONCAT(N'Respaldo de la corrida ', @id, N': ', @n, N' renglones restaurados en una copia (control: ', @reg, N'; consecutivo ', ISNULL(CAST(@folio AS NVARCHAR(12)), N'vacío'), N')',
                              CASE WHEN @faltan IS NOT NULL THEN N' · columnas del DAT que no trae: ' + LEFT(@faltan, 300) ELSE N'' END,
                              CASE WHEN ISNULL(@vac, 0) + @rep + @rep2 > 0 THEN CONCAT(N' · riesgo vacío ', ISNULL(@vac, 0), N', riesgo repetido ', @rep, N', CUENTA2 repetida ', @rep2) ELSE N'' END);
            INSERT INTO #rev VALUES (1, N'Restaurar el último respaldo del DAT',
                                     CASE WHEN @n = @reg AND @faltan IS NULL AND ISNULL(@vac, 0) + @rep + @rep2 = 0 AND @folio IS NOT NULL THEN 'OK' ELSE 'FALLA' END, @det);
        END TRY
        BEGIN CATCH
            SET @det = LEFT(CONCAT(N'Respaldo de la corrida ', @id, N' no se pudo restaurar en una copia: ', ERROR_MESSAGE()), 1000);
            INSERT INTO #rev VALUES (1, N'Restaurar el último respaldo del DAT', 'FALLA', @det);
        END CATCH;
    END;
    /* Respaldo completo de la base: que exista uno reciente (ops.sp_respaldar_bd, job "Banbaj 486 respaldo") */
    DECLARE @bak NVARCHAR(400), @tmp SYSNAME = DB_NAME() + N'_PRUEBA_RESTAURA', @carp NVARCHAR(400), @mv NVARCHAR(MAX), @ndat INT;
    SELECT TOP (1) @ult = s.backup_finish_date, @bak = f.physical_device_name
    FROM msdb.dbo.backupset s JOIN msdb.dbo.backupmediafamily f ON f.media_set_id = s.media_set_id
    WHERE s.database_name = DB_NAME() AND s.type = 'D' ORDER BY s.backup_finish_date DESC;
    SET @det = CASE WHEN @ult IS NULL THEN N'La base no tiene ningún respaldo completo. Revisar el job "Banbaj 486 respaldo" (ops.sp_respaldar_bd) y la carpeta RESPALDO_BD_RUTA.'
                    ELSE CONCAT(N'Último respaldo completo: ', CONVERT(CHAR(16), @ult, 120), N' (hace ', DATEDIFF(DAY, @ult, GETDATE()), N' días; máximo ', @dias, N') en ', @bak) END;
    INSERT INTO #rev VALUES (2, N'Respaldo completo de la base', CASE WHEN @ult IS NOT NULL AND DATEDIFF(DAY, @ult, GETDATE()) <= @dias THEN 'OK' ELSE 'FALLA' END, @det);
    /* Restauración de verdad: el último respaldo se restaura en una base temporal (con sus archivos en la carpeta de respaldos),
       se revisa con DBCC CHECKDB y que el DAT se pueda leer, y se borra. Pide espacio libre del tamaño de la base. */
    DECLARE @base_gb DECIMAL(18,1) = (SELECT CAST(SUM(CAST(size AS BIGINT)) * 8 / 1048576.0 AS DECIMAL(18,1)) FROM sys.database_files);
    IF @bak IS NOT NULL AND ISNULL(cfg.fn_param('486', 'RESPALDO_BD_PROBAR_RESTAURA'), '1') = '1' AND ops.fn_espacio_libre_gb(@bak) < @base_gb * 1.1
    BEGIN
        SET @det = CONCAT(N'No hay espacio para restaurar la prueba: la base ocupa ', @base_gb, N' GB y hay ', ops.fn_espacio_libre_gb(@bak), N' GB libres junto a ', @bak, N'.');
        INSERT INTO #rev VALUES (3, N'Restaurar el respaldo de la base', 'FALLA', @det);
    END
    ELSE IF @bak IS NOT NULL AND ISNULL(cfg.fn_param('486', 'RESPALDO_BD_PROBAR_RESTAURA'), '1') = '1'
    BEGIN
        SET @carp = LEFT(@bak, LEN(@bak) - CHARINDEX(CASE WHEN @bak LIKE N'%\%' THEN N'\' ELSE N'/' END, REVERSE(@bak)) + 1);
        SELECT @mv = STRING_AGG(CAST(CONCAT(N'MOVE N''', REPLACE(name, N'''', N''''''), N''' TO N''', REPLACE(@carp, N'''', N''''''), @tmp, N'_', file_id,
                                            CASE type WHEN 1 THEN N'.ldf' ELSE N'.mdf' END, N'''') AS NVARCHAR(MAX)), N', ')
        FROM sys.database_files;
        BEGIN TRY
            SET @sql = N'IF DB_ID(N''' + @tmp + N''') IS NOT NULL DROP DATABASE ' + QUOTENAME(@tmp) + N'; '
                     + N'RESTORE DATABASE ' + QUOTENAME(@tmp) + N' FROM DISK = N''' + REPLACE(@bak, N'''', N'''''') + N''' WITH ' + @mv + N', RECOVERY, CHECKSUM, STATS = 100;';
            EXEC (@sql);
            SET @sql = N'DBCC CHECKDB (' + QUOTENAME(@tmp) + N') WITH NO_INFOMSGS, PHYSICAL_ONLY;';
            EXEC (@sql);
            SET @sql = N'SELECT @n = COUNT(*) FROM ' + QUOTENAME(@tmp) + N'.dat.DAT_486;';
            EXEC sp_executesql @sql, N'@n INT OUTPUT', @n = @ndat OUTPUT;
            SET @det = CONCAT(N'Se restauró ', @bak, N' en ', @tmp, N', DBCC CHECKDB sin errores, DAT con ', @ndat, N' cuentas; la base temporal se borró.');
            INSERT INTO #rev VALUES (3, N'Restaurar el respaldo de la base', 'OK', @det);
        END TRY
        BEGIN CATCH
            SET @det = LEFT(CONCAT(N'No se pudo restaurar ', @bak, N' en una base temporal: ', ERROR_MESSAGE()), 1000);
            INSERT INTO #rev VALUES (3, N'Restaurar el respaldo de la base', 'FALLA', @det);
        END CATCH;
        BEGIN TRY
            SET @sql = N'IF DB_ID(N''' + @tmp + N''') IS NOT NULL DROP DATABASE ' + QUOTENAME(@tmp) + N';';
            EXEC (@sql);
        END TRY
        BEGIN CATCH
        END CATCH;
    END;

    INSERT INTO ops.MANTENIMIENTO (REVISION, RESULTADO, DETALLE) SELECT REVISION, RESULTADO, DETALLE FROM #rev ORDER BY O;
    SET @fallas = (SELECT COUNT(*) FROM #rev WHERE RESULTADO = 'FALLA');
    SELECT REVISION, RESULTADO, DETALLE FROM #rev ORDER BY O;
END;
GO

/* Retención: borra lo viejo, de a poco (lotes) para no crecer el log.
     ops.SALIDA_LINEA y ops.CYBER_SCRIPT   corridas de hace más de RETENCION_SALIDAS_DIAS (90): los archivos ya están en disco
     ops.BITACORA, ops.RECHAZO              más de RETENCION_BITACORA_DIAS (365)
     ops.CONCILIACION                       más de RETENCION_SALIDAS_DIAS
     mail.ENVIO                             se vacía el cuerpo de los de más de RETENCION_CORREOS_DIAS (180); el renglón queda
     ops.DAT_CAMBIO_DIRECTO                 los resúmenes de corridas y del job de más de RETENCION_BITACORA_DIAS
                                            (los cambios a mano y su detalle no se borran)
     carpetas <RUTA_SALIDA>\<AAAAMMDD>_corrida<ID>  de más de RETENCION_SALIDAS_DIAS (xp_cmdshell rmdir)
   Nunca toca corridas de los últimos 30 días ni las que tienen respaldo vigente (las que se pueden revertir).
   No se borran: ops.CORRIDA, el histórico de folios, los historiales de parámetros, layout y DAT, ni los bloqueos.
   @confirmar = 0 solo dice cuánto borraría. */
CREATE OR ALTER PROCEDURE ops.sp_retencion
    @confirmar BIT = 0,
    @lote      INT = 20000
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @d_sal INT = ISNULL(TRY_CONVERT(INT, cfg.fn_param('486', 'RETENCION_SALIDAS_DIAS')), 90),
            @d_bit INT = ISNULL(TRY_CONVERT(INT, cfg.fn_param('486', 'RETENCION_BITACORA_DIAS')), 365),
            @d_cor INT = ISNULL(TRY_CONVERT(INT, cfg.fn_param('486', 'RETENCION_CORREOS_DIAS')), 180),
            @n INT, @tot INT, @hoy DATE = CAST(GETDATE() AS DATE);
    IF @d_sal < 30 SET @d_sal = 30;
    IF @d_bit < 30 SET @d_bit = 30;
    IF @d_cor < 30 SET @d_cor = 30;
    CREATE TABLE #viejas (ID_CORRIDA INT PRIMARY KEY, GRUPO CHAR(1));
    INSERT INTO #viejas (ID_CORRIDA, GRUPO)
    SELECT c.ID_CORRIDA, CASE WHEN c.INICIO < DATEADD(DAY, -@d_bit, @hoy) THEN 'B' ELSE 'S' END
    FROM ops.CORRIDA c
    WHERE c.INICIO < DATEADD(DAY, -@d_sal, @hoy)
      AND c.ID_CORRIDA < ISNULL((SELECT MIN(ID_CORRIDA) FROM ops.RESPALDO_CONTROL), 2147483647);
    CREATE TABLE #res (O INT, QUE NVARCHAR(100), N INT);
    INSERT INTO #res SELECT 1, N'ops.SALIDA_LINEA', COUNT(*) FROM ops.SALIDA_LINEA s JOIN #viejas v ON v.ID_CORRIDA = s.ID_CORRIDA;
    INSERT INTO #res SELECT 2, N'ops.CYBER_SCRIPT', COUNT(*) FROM ops.CYBER_SCRIPT s JOIN #viejas v ON v.ID_CORRIDA = s.ID_CORRIDA;
    INSERT INTO #res SELECT 3, N'ops.BITACORA', COUNT(*) FROM ops.BITACORA b JOIN #viejas v ON v.ID_CORRIDA = b.ID_CORRIDA AND v.GRUPO = 'B';
    INSERT INTO #res SELECT 4, N'ops.RECHAZO', COUNT(*) FROM ops.RECHAZO r JOIN #viejas v ON v.ID_CORRIDA = r.ID_CORRIDA AND v.GRUPO = 'B';
    INSERT INTO #res SELECT 5, N'ops.CONCILIACION', COUNT(*) FROM ops.CONCILIACION WHERE FECHA < DATEADD(DAY, -@d_sal, @hoy);
    INSERT INTO #res SELECT 6, N'mail.ENVIO (cuerpo)', COUNT(*) FROM mail.ENVIO WHERE FECHA < DATEADD(DAY, -@d_cor, @hoy) AND CUERPO IS NOT NULL;
    INSERT INTO #res SELECT 7, N'ops.DAT_CAMBIO_DIRECTO (corridas y job)', COUNT(*) FROM ops.DAT_CAMBIO_DIRECTO WHERE FECHA < DATEADD(DAY, -@d_bit, @hoy) AND ORIGEN IN ('CORRIDA', 'JOB');
    /* Carpetas de salida de cada corrida (<RUTA_SALIDA>\<AAAAMMDD>_corrida<ID>\) de más de RETENCION_SALIDAS_DIAS: ya se arribaron */
    DECLARE @salida NVARCHAR(400) = ISNULL(cfg.fn_param('486', 'RUTA_SALIDA'), N'D:\BANBAJ\486\SALIDA\'), @carp NVARCHAR(600), @cmd NVARCHAR(1000);
    IF RIGHT(@salida, 1) NOT IN (N'\', N'/') SET @salida += N'\';
    CREATE TABLE #dirs (subdirectory NVARCHAR(512), depth INT);
    BEGIN TRY
        INSERT INTO #dirs EXEC master.sys.xp_dirtree @salida, 1, 0;
    END TRY
    BEGIN CATCH
    END CATCH;
    DELETE FROM #dirs WHERE subdirectory NOT LIKE N'[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][_]corrida%'
                         OR TRY_CONVERT(DATE, LEFT(subdirectory, 8), 112) IS NULL OR TRY_CONVERT(DATE, LEFT(subdirectory, 8), 112) >= DATEADD(DAY, -@d_sal, @hoy);
    INSERT INTO #res SELECT 8, CONCAT(N'Carpetas de salida en ', @salida), COUNT(*) FROM #dirs;
    IF @confirmar = 1
    BEGIN
        SET @n = 1; WHILE @n > 0 BEGIN DELETE TOP (@lote) s FROM ops.SALIDA_LINEA s JOIN #viejas v ON v.ID_CORRIDA = s.ID_CORRIDA; SET @n = @@ROWCOUNT; END;
        SET @n = 1; WHILE @n > 0 BEGIN DELETE TOP (@lote) s FROM ops.CYBER_SCRIPT s JOIN #viejas v ON v.ID_CORRIDA = s.ID_CORRIDA; SET @n = @@ROWCOUNT; END;
        SET @n = 1; WHILE @n > 0 BEGIN DELETE TOP (@lote) b FROM ops.BITACORA b JOIN #viejas v ON v.ID_CORRIDA = b.ID_CORRIDA AND v.GRUPO = 'B'; SET @n = @@ROWCOUNT; END;
        SET @n = 1; WHILE @n > 0 BEGIN DELETE TOP (@lote) r FROM ops.RECHAZO r JOIN #viejas v ON v.ID_CORRIDA = r.ID_CORRIDA AND v.GRUPO = 'B'; SET @n = @@ROWCOUNT; END;
        SET @n = 1; WHILE @n > 0 BEGIN DELETE TOP (@lote) FROM ops.CONCILIACION WHERE FECHA < DATEADD(DAY, -@d_sal, @hoy); SET @n = @@ROWCOUNT; END;
        SET @n = 1; WHILE @n > 0 BEGIN UPDATE TOP (@lote) mail.ENVIO SET CUERPO = NULL WHERE FECHA < DATEADD(DAY, -@d_cor, @hoy) AND CUERPO IS NOT NULL; SET @n = @@ROWCOUNT; END;
        SET @n = 1; WHILE @n > 0 BEGIN DELETE TOP (@lote) FROM ops.DAT_CAMBIO_DIRECTO WHERE FECHA < DATEADD(DAY, -@d_bit, @hoy) AND ORIGEN IN ('CORRIDA', 'JOB'); SET @n = @@ROWCOUNT; END;
        DECLARE cd CURSOR LOCAL FAST_FORWARD FOR SELECT subdirectory FROM #dirs;
        OPEN cd; FETCH NEXT FROM cd INTO @carp;
        WHILE @@FETCH_STATUS = 0
        BEGIN
            SET @cmd = N'rmdir /s /q "' + @salida + @carp + N'"';
            BEGIN TRY
                EXEC master.sys.xp_cmdshell @cmd, NO_OUTPUT;
            END TRY
            BEGIN CATCH
            END CATCH;
            FETCH NEXT FROM cd INTO @carp;
        END;
        CLOSE cd; DEALLOCATE cd;
    END;
    INSERT INTO ops.MANTENIMIENTO (REVISION, RESULTADO, DETALLE)
    SELECT N'Retención: ' + QUE, CASE WHEN @confirmar = 1 THEN 'BORRADO' ELSE 'A BORRAR' END,
           CONCAT(N, CASE WHEN O = 8 THEN N' carpetas' ELSE N' renglones' END,
                  CASE WHEN O IN (1, 2, 5, 8) THEN CONCAT(N' (más de ', @d_sal, N' días)') WHEN O IN (3, 4, 7) THEN CONCAT(N' (más de ', @d_bit, N' días)') ELSE CONCAT(N' (más de ', @d_cor, N' días)') END)
    FROM #res WHERE N > 0 OR @confirmar = 0;
    SELECT QUE AS TABLA, N AS RENGLONES, CASE WHEN @confirmar = 1 THEN 'BORRADO' ELSE 'A BORRAR (corre con @confirmar = 1)' END AS ACCION FROM #res ORDER BY O;
END;
GO

/* Job semanal "Banbaj 486 mantenimiento": retención + prueba de restauración; si algo falla, hallazgo */
CREATE OR ALTER PROCEDURE ops.sp_mantenimiento
    @confirmar BIT = 1
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @f INT, @c INT = ISNULL((SELECT MAX(ID_CORRIDA) FROM ops.CORRIDA WHERE CLIENTE = '486'), 0), @msg NVARCHAR(4000), @tabla NVARCHAR(MAX),
            @desde DATETIME2(0) = SYSDATETIME();
    EXEC ops.sp_retencion @confirmar = @confirmar;
    IF @confirmar = 1
        BEGIN TRY
            EXEC ops.sp_mantener_indices;                 -- sql/66
        END TRY
        BEGIN CATCH
        END CATCH;
    EXEC ops.sp_probar_restauracion @fallas = @f OUTPUT;
    BEGIN TRY
        EXEC ops.sp_revision_dba @guardar = 1;            -- sql/66: lo que esté en FALLA o AVISO queda en ops.MANTENIMIENTO
    END TRY
    BEGIN CATCH
    END CATCH;
    SET @f += (SELECT COUNT(*) FROM ops.MANTENIMIENTO WHERE FECHA >= @desde AND REVISION LIKE N'DBA %' AND RESULTADO = 'FALLA');
    SET @msg = CONCAT(N'Mantenimiento: ', CASE WHEN @f = 0 THEN N'restauración y respaldo de la base OK' ELSE CONCAT(@f, N' revisión(es) con FALLA') END);
    IF @c > 0
    BEGIN
        DECLARE @est VARCHAR(10) = CASE WHEN @f = 0 THEN 'OK' ELSE 'AVISO' END;
        EXEC ops.sp_log @c, 'MANTENIMIENTO', @est, @f, @msg;
    END;
    IF @f > 0 AND @c > 0
    BEGIN
        SET @tabla = (SELECT REVISION AS [Revisión], RESULTADO AS [Resultado], ISNULL(DETALLE, N'') AS [Detalle]
                      FROM ops.MANTENIMIENTO WHERE FECHA >= @desde ORDER BY ID FOR JSON PATH);
        BEGIN TRY
            EXEC mail.sp_hallazgo @c, N'Mantenimiento con fallas', @msg,
                 N'Si el respaldo del DAT no se restaura, revisar ops.RESPALDO_DAT_486 contra el DAT (columnas nuevas). Si la base no tiene respaldo completo reciente, pedirlo a sistemas. Historial: SELECT * FROM ops.MANTENIMIENTO ORDER BY ID DESC;', @tabla;
        END TRY
        BEGIN CATCH
        END CATCH;
    END;
END;
GO

/* ---------- Respaldo de la base en RESPALDO_BD_RUTA (job diario "Banbaj 486 respaldo") ---------- */
/* Respaldo completo con CHECKSUM (y compresión si la edición la tiene), se verifica con RESTORE VERIFYONLY y se borran los
   .bak de más de RESPALDO_BD_DIAS_GUARDAR días de esa carpeta. Si falla, hallazgo. */
CREATE OR ALTER PROCEDURE ops.sp_respaldar_bd
    @resultado NVARCHAR(400) = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @ruta NVARCHAR(400) = ISNULL(NULLIF(LTRIM(RTRIM(cfg.fn_param('486', 'RESPALDO_BD_RUTA'))), N''), N'D:\Respaldos_BD_BNBJ\'),
            @guardar INT = ISNULL(TRY_CONVERT(INT, cfg.fn_param('486', 'RESPALDO_BD_DIAS_GUARDAR')), 14),
            @sep NCHAR(1), @archivo NVARCHAR(500), @sql NVARCHAR(MAX), @comp NVARCHAR(30), @ini DATETIME2(0) = SYSDATETIME(),
            @c INT = ISNULL((SELECT MAX(ID_CORRIDA) FROM ops.CORRIDA WHERE CLIENTE = '486'), 0), @mb DECIMAL(18,1), @det NVARCHAR(1000), @corte DATETIME;
    IF @guardar < 3 SET @guardar = 3;
    SET @sep = CASE WHEN @ruta LIKE N'%/%' THEN N'/' ELSE N'\' END;
    IF RIGHT(@ruta, 1) <> @sep SET @ruta += @sep;
    SET @archivo = CONCAT(@ruta, DB_NAME(), N'_FULL_', FORMAT(@ini, 'yyyyMMdd_HHmm'), N'.bak');
    SET @comp = CASE WHEN CAST(SERVERPROPERTY('EngineEdition') AS INT) = 4 THEN N'' ELSE N', COMPRESSION' END;   -- Express no comprime
    DECLARE @libre DECIMAL(18,1), @necesita DECIMAL(18,1), @min_gb DECIMAL(18,1) = ISNULL(TRY_CONVERT(DECIMAL(18,1), cfg.fn_param('486', 'ESPACIO_MIN_LIBRE_GB')), 50),
            @copias INT = ISNULL(TRY_CONVERT(INT, cfg.fn_param('486', 'RESPALDO_BD_MIN_COPIAS')), 3), @corte2 DATETIME, @liberado NVARCHAR(200) = N'';
    BEGIN TRY
        EXEC master.dbo.xp_create_subdir @ruta;
        /* ¿Cabe? Lo que pesó el último respaldo + 20% (o un tercio de la base si es el primero) */
        SET @necesita = ISNULL((SELECT TOP (1) CAST(ISNULL(compressed_backup_size, backup_size) * 1.2 / 1073741824.0 AS DECIMAL(18,1))
                                FROM msdb.dbo.backupset WHERE database_name = DB_NAME() AND type = 'D' ORDER BY backup_finish_date DESC),
                               (SELECT CAST(SUM(CAST(FILEPROPERTY(name, 'SpaceUsed') AS BIGINT)) * 8 / 1048576.0 / 3 AS DECIMAL(18,1)) FROM sys.database_files WHERE type = 0));
        SET @libre = ops.fn_espacio_libre_gb(@ruta);
        IF @libre IS NOT NULL AND @libre < @necesita
        BEGIN
            /* Se borran los respaldos más viejos, conservando siempre los RESPALDO_BD_MIN_COPIAS más recientes */
            SELECT @corte2 = MIN(backup_start_date) FROM (SELECT TOP (@copias) backup_start_date FROM msdb.dbo.backupset
                                                          WHERE database_name = DB_NAME() AND type = 'D' ORDER BY backup_finish_date DESC) x;
            IF @corte2 IS NOT NULL
            BEGIN TRY
                EXEC master.sys.xp_delete_file 0, @ruta, N'bak', @corte2, 0;
                SET @liberado = CONCAT(N' · por espacio se borraron los respaldos anteriores al ', CONVERT(CHAR(16), @corte2, 120));
            END TRY
            BEGIN CATCH
            END CATCH;
            SET @libre = ops.fn_espacio_libre_gb(@ruta);
            IF @libre < @necesita
            BEGIN
                SET @det = CONCAT(N'No cabe el respaldo: se necesitan unos ', @necesita, N' GB y hay ', @libre, N' GB libres en la unidad de ', @ruta,
                                  N' (ya se conservan solo los ', @copias, N' más recientes). Liberar espacio en la unidad.');
                THROW 50981, @det, 1;
            END;
        END;
        SET @sql = N'BACKUP DATABASE ' + QUOTENAME(DB_NAME()) + N' TO DISK = N''' + REPLACE(@archivo, N'''', N'''''')
                 + N''' WITH INIT, CHECKSUM' + @comp + N', NAME = N''Banbaj 486 respaldo completo'', STATS = 100;';
        EXEC (@sql);
        SET @sql = N'RESTORE VERIFYONLY FROM DISK = N''' + REPLACE(@archivo, N'''', N'''''') + N''' WITH CHECKSUM;';
        EXEC (@sql);
        SELECT TOP (1) @mb = CAST(ISNULL(compressed_backup_size, backup_size) / 1048576.0 AS DECIMAL(18,1))
        FROM msdb.dbo.backupset WHERE database_name = DB_NAME() AND type = 'D' ORDER BY backup_finish_date DESC;
        /* Los respaldos viejos de esa carpeta */
        SET @corte = DATEADD(DAY, -@guardar, GETDATE());
        BEGIN TRY
            EXEC master.sys.xp_delete_file 0, @ruta, N'bak', @corte, 0;
        END TRY
        BEGIN CATCH
        END CATCH;
        SET @libre = ops.fn_espacio_libre_gb(@ruta);
        SET @det = CONCAT(N'Respaldo completo en ', @archivo, N' (', @mb, N' MB, ', DATEDIFF(SECOND, @ini, SYSDATETIME()), N' s), verificado; se guardan ', @guardar, N' días',
                          ISNULL(CONCAT(N' · libres ', @libre, N' GB'), N''), @liberado);
        INSERT INTO ops.MANTENIMIENTO (REVISION, RESULTADO, DETALLE) VALUES (N'Respaldo de la base', 'OK', @det);
        IF @c > 0 EXEC ops.sp_log @c, 'RESPALDO BD', 'OK', NULL, @det;
        SET @resultado = LEFT(N'RESPALDO OK: ' + @archivo, 400);
        IF @libre < @min_gb AND @c > 0
        BEGIN TRY
            SET @det = CONCAT(N'Quedan ', @libre, N' GB libres en la unidad de ', @ruta, N' (mínimo ', @min_gb, N' GB, ESPACIO_MIN_LIBRE_GB).');
            EXEC mail.sp_hallazgo @c, N'Poco espacio para respaldos', @det,
                 N'Bajar RESPALDO_BD_DIAS_GUARDAR o RETENCION_SALIDAS_DIAS, o liberar espacio en la unidad. Detalle: EXEC ops.sp_revision_dba;';
        END TRY
        BEGIN CATCH
        END CATCH;
    END TRY
    BEGIN CATCH
        SET @det = LEFT(CONCAT(N'No se pudo respaldar la base en ', @ruta, N': ', ERROR_MESSAGE()), 1000);
        INSERT INTO ops.MANTENIMIENTO (REVISION, RESULTADO, DETALLE) VALUES (N'Respaldo de la base', 'FALLA', @det);
        IF @c > 0
        BEGIN
            EXEC ops.sp_log @c, 'RESPALDO BD', 'ERROR', NULL, @det;
            BEGIN TRY
                EXEC mail.sp_hallazgo @c, N'Respaldo de la base con error', @det,
                     N'Revisar que exista la unidad y carpeta RESPALDO_BD_RUTA, que la cuenta del servicio de SQL Server pueda escribir ahí y que haya espacio. Luego: EXEC ops.sp_respaldar_bd;';
            END TRY
            BEGIN CATCH
            END CATCH;
        END;
        SET @resultado = LEFT(N'RESPALDO CON ERROR: ' + @det, 400);
    END CATCH;
END;
GO

/* El control de saldos fuera de rango se descartó (es tema de operación, no está en los criterios del cliente) */
DROP PROCEDURE IF EXISTS ops.sp_act_validar_saldos;
GO
