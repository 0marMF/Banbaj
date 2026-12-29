USE [BNABAJ_486];   -- base del 486 (si la instalas con otro nombre, cámbialo aquí)
GO
/* =====================================================================
   Banbaj · 25 Correo dinámico
   ---------------------------------------------------------------------
   mail.sp_enviar               arma destinatarios desde mail.DESTINATARIO,
                                reemplaza marcadores y envía por Database Mail
   mail.sp_destinatario_alta    agrega (o reactiva) un correo en una lista
   mail.sp_destinatario_baja    da de baja un correo (no se borra: queda historial)

   Marcadores en ASUNTO y CUERPO_HTML:
     {{FECHA}}           fecha de hoy dd/mm/aaaa
     {{FECHA_PROCESO}}   fecha de la corrida dd/mm/aaaa
     {{ID_CORRIDA}} {{CLIENTE}}
     {{FRAG:<codigo>}}   HTML de mail.FRAGMENTO (firma, aviso de confidencialidad)
     {{<LLAVE>}}         cualquier llave del JSON @valores, ej. {"REGISTROS":15}

   Un error de correo NO detiene el proceso: se registra en mail.ENVIO y
   el SP regresa 1. El adjunto debe ser una ruta visible para el servicio
   de SQL Server; el zip con contraseña se arma antes, en un paso del job.
   ===================================================================== */
SET NOCOUNT ON;
GO

CREATE OR ALTER PROCEDURE mail.sp_enviar
    @plantilla   VARCHAR(60),
    @id_corrida  INT           = NULL,
    @valores     NVARCHAR(MAX) = NULL,     -- JSON plano {"LLAVE":"valor"}
    @adjuntos    NVARCHAR(MAX) = NULL,     -- rutas separadas por ';'
    @solo_prueba BIT           = 0         -- 1 = no envía; devuelve el correo armado
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @lista VARCHAR(60), @perfil SYSNAME, @asunto NVARCHAR(255), @cuerpo NVARCHAR(MAX), @imp VARCHAR(6),
            @para NVARCHAR(MAX), @cc NVARCHAR(MAX), @cco NVARCHAR(MAX), @mid INT,
            @cliente VARCHAR(10), @fecha_proc DATE, @k NVARCHAR(400), @v NVARCHAR(MAX);

    SELECT @lista = LISTA, @perfil = PERFIL_DBMAIL, @asunto = ASUNTO, @cuerpo = CUERPO_HTML, @imp = IMPORTANCIA
    FROM mail.PLANTILLA WHERE CODIGO = @plantilla AND ACTIVO = 1;

    IF @lista IS NULL
    BEGIN
        INSERT INTO mail.ENVIO (ID_CORRIDA, PLANTILLA, ESTATUS, ERROR)
        VALUES (@id_corrida, @plantilla, 'ERROR', N'Plantilla inexistente o inactiva');
        RETURN 1;
    END;

    /* Corrida en silencio (@sin_correos = 1): no salen los correos a Operación y AEM; queda registro OMITIDO */
    IF @id_corrida IS NOT NULL AND ops.fn_corrida_sin_correos(@id_corrida) = 1
       AND EXISTS (SELECT 1 FROM STRING_SPLIT(ISNULL(NULLIF(cfg.fn_param((SELECT CLIENTE FROM ops.CORRIDA WHERE ID_CORRIDA = @id_corrida), 'CORREO_LISTAS_SILENCIO'), N''),
                                                       N'OPERACION_ASIG_486,DEVOLUCION_OPERACION_486,DEVOLUCION_AEM_486,AEM_486'), N',')
                   WHERE LTRIM(RTRIM(value)) = @lista)
    BEGIN
        INSERT INTO mail.ENVIO (ID_CORRIDA, PLANTILLA, ASUNTO, ADJUNTOS, ESTATUS, ERROR)
        VALUES (@id_corrida, @plantilla, @asunto, @adjuntos, 'OMITIDO', N'Corrida en silencio (@sin_correos = 1): no se manda a la lista ' + @lista);
        RETURN 0;
    END;

    SELECT @para = PARA, @cc = CC, @cco = CCO FROM mail.v_LISTA_RESUELTA WHERE LISTA = @lista;
    IF @para IS NULL AND @cc IS NULL AND @cco IS NULL
    BEGIN
        INSERT INTO mail.ENVIO (ID_CORRIDA, PLANTILLA, ASUNTO, ESTATUS, ERROR)
        VALUES (@id_corrida, @plantilla, @asunto, 'SIN_DESTINO', N'La lista ' + @lista + N' no tiene destinatarios vigentes');
        RETURN 1;
    END;

    /* Fragmentos */
    DECLARE frag CURSOR LOCAL FAST_FORWARD FOR SELECT CODIGO, HTML FROM mail.FRAGMENTO;
    OPEN frag; FETCH NEXT FROM frag INTO @k, @v;
    WHILE @@FETCH_STATUS = 0
    BEGIN
        SET @cuerpo = REPLACE(@cuerpo, N'{{FRAG:' + @k + N'}}', @v);
        FETCH NEXT FROM frag INTO @k, @v;
    END;
    CLOSE frag; DEALLOCATE frag;

    /* Marcadores fijos */
    SELECT @cliente = CLIENTE, @fecha_proc = FECHA_PROCESO FROM ops.CORRIDA WHERE ID_CORRIDA = @id_corrida;
    SET @asunto = REPLACE(REPLACE(REPLACE(REPLACE(@asunto,
                  N'{{FECHA}}', CONVERT(CHAR(10), GETDATE(), 103)),
                  N'{{FECHA_PROCESO}}', ISNULL(CONVERT(CHAR(10), @fecha_proc, 103), N'')),
                  N'{{ID_CORRIDA}}', ISNULL(CAST(@id_corrida AS NVARCHAR(12)), N'')),
                  N'{{CLIENTE}}', ISNULL(@cliente, N''));
    SET @cuerpo = REPLACE(REPLACE(REPLACE(REPLACE(@cuerpo,
                  N'{{FECHA}}', CONVERT(CHAR(10), GETDATE(), 103)),
                  N'{{FECHA_PROCESO}}', ISNULL(CONVERT(CHAR(10), @fecha_proc, 103), N'')),
                  N'{{ID_CORRIDA}}', ISNULL(CAST(@id_corrida AS NVARCHAR(12)), N'')),
                  N'{{CLIENTE}}', ISNULL(@cliente, N''));

    /* Marcadores del JSON (el valor se escapa para HTML en el cuerpo) */
    IF ISJSON(@valores) = 1
    BEGIN
        DECLARE val CURSOR LOCAL FAST_FORWARD FOR SELECT [key], [value] FROM OPENJSON(@valores);
        OPEN val; FETCH NEXT FROM val INTO @k, @v;
        WHILE @@FETCH_STATUS = 0
        BEGIN
            /* El asunto es NVARCHAR(255): sin CAST a MAX, un valor de más de 4000 caracteres (las tablas HTML_*) da error 8152 */
            IF @k NOT LIKE N'HTML[_]%'
                SET @asunto = LEFT(REPLACE(CAST(@asunto AS NVARCHAR(MAX)), N'{{' + @k + N'}}', ISNULL(@v, N'')), 255);
            SET @cuerpo = REPLACE(@cuerpo, N'{{' + @k + N'}}',
                          CASE WHEN @k LIKE N'HTML[_]%' THEN ISNULL(@v, N'')       -- HTML_*: ya viene armado y escapado (mail.sp_hallazgo)
                               ELSE REPLACE(REPLACE(REPLACE(ISNULL(@v, N''), N'&', N'&amp;'), N'<', N'&lt;'), N'>', N'&gt;') END);
            FETCH NEXT FROM val INTO @k, @v;
        END;
        CLOSE val; DEALLOCATE val;
    END;

    /* El equipo de Asignaciones va en copia oculta en todo correo que sale a otras listas (parámetro CORREO_CCO_EQUIPO, una lista) */
    DECLARE @lista_eq NVARCHAR(50) = ISNULL(NULLIF(LTRIM(RTRIM(cfg.fn_param(ISNULL(@cliente, '486'), 'CORREO_CCO_EQUIPO'))), N''), N'ASIGNACIONES_486');
    IF @lista_eq <> N'-' AND @lista <> @lista_eq
    BEGIN
        DECLARE @eq NVARCHAR(MAX) = (SELECT CONCAT(PARA, N';', CC, N';', CCO) FROM mail.v_LISTA_RESUELTA WHERE LISTA = @lista_eq);
        DECLARE @ya NVARCHAR(MAX) = N';' + REPLACE(LOWER(CONCAT(@para, N';', @cc, N';', @cco)), N' ', N'') + N';';
        SET @eq = (SELECT STRING_AGG(CAST(x AS NVARCHAR(MAX)), N';')
                   FROM (SELECT DISTINCT LTRIM(RTRIM(value)) AS x FROM STRING_SPLIT(@eq, N';') WHERE LTRIM(RTRIM(value)) <> N'') d
                   WHERE CHARINDEX(N';' + LOWER(x) + N';', @ya) = 0);
        IF @eq IS NOT NULL SET @cco = CONCAT(NULLIF(@cco, N'') + N';', @eq);
    END;

    /* Pruebas de entorno: con CORREO_PRUEBA_PARA todo correo va solo a esa dirección, con [PRUEBA] en el asunto */
    DECLARE @redir NVARCHAR(400) = NULLIF(LTRIM(RTRIM(cfg.fn_param(ISNULL(@cliente, '486'), 'CORREO_PRUEBA_PARA'))), N'');
    IF @redir IS NOT NULL
        SELECT @para = @redir, @cc = NULL, @cco = NULL, @asunto = LEFT(N'[PRUEBA] ' + @asunto, 255);

    IF @solo_prueba = 1
    BEGIN
        INSERT INTO mail.ENVIO (ID_CORRIDA, PLANTILLA, PARA, CC, CCO, ASUNTO, ADJUNTOS, ESTATUS)
        VALUES (@id_corrida, @plantilla, @para, @cc, @cco, @asunto, @adjuntos, 'PRUEBA');
        SELECT @para AS PARA, @cc AS CC, @cco AS CCO, @asunto AS ASUNTO, @cuerpo AS CUERPO_HTML, @adjuntos AS ADJUNTOS;
        RETURN 0;
    END;

    BEGIN TRY
        EXEC msdb.dbo.sp_send_dbmail
             @profile_name          = @perfil,
             @recipients            = @para,
             @copy_recipients       = @cc,
             @blind_copy_recipients = @cco,
             @subject               = @asunto,
             @body                  = @cuerpo,
             @body_format           = 'HTML',
             @importance            = @imp,
             @file_attachments      = @adjuntos,
             @mailitem_id           = @mid OUTPUT;
        INSERT INTO mail.ENVIO (ID_CORRIDA, PLANTILLA, PARA, CC, CCO, ASUNTO, ADJUNTOS, MAILITEM_ID, ESTATUS, CUERPO, PERFIL, IMPORTANCIA)
        VALUES (@id_corrida, @plantilla, @para, @cc, @cco, @asunto, @adjuntos, @mid, 'ENVIADO', @cuerpo, @perfil, @imp);
        IF @id_corrida IS NOT NULL EXEC ops.sp_log @id_corrida, 'CORREO', 'OK', NULL, @plantilla;
        RETURN 0;
    END TRY
    BEGIN CATCH
        DECLARE @err NVARCHAR(4000) = ERROR_MESSAGE();
        INSERT INTO mail.ENVIO (ID_CORRIDA, PLANTILLA, PARA, CC, CCO, ASUNTO, ADJUNTOS, ESTATUS, ERROR, CUERPO, PERFIL, IMPORTANCIA)
        VALUES (@id_corrida, @plantilla, @para, @cc, @cco, @asunto, @adjuntos, 'ERROR', @err, @cuerpo, @perfil, @imp);
        IF @id_corrida IS NOT NULL EXEC ops.sp_log @id_corrida, 'CORREO', 'AVISO', NULL, @err;
        RETURN 1;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE mail.sp_destinatario_alta
    @lista   VARCHAR(60),
    @email   VARCHAR(320),
    @tipo    VARCHAR(3)    = 'TO',
    @nombre  NVARCHAR(150) = NULL,
    @desde   DATE          = NULL,
    @hasta   DATE          = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET @email = LOWER(LTRIM(RTRIM(@email)));
    IF NOT EXISTS (SELECT 1 FROM mail.LISTA WHERE CODIGO = @lista)
        THROW 50060, 'La lista no existe en mail.LISTA.', 1;

    IF EXISTS (SELECT 1 FROM mail.DESTINATARIO WHERE LISTA = @lista AND EMAIL = @email AND TIPO = @tipo)
        UPDATE mail.DESTINATARIO
        SET ACTIVO = 1, NOMBRE = ISNULL(@nombre, NOMBRE),
            VIGENTE_DESDE = ISNULL(@desde, CAST(GETDATE() AS DATE)), VIGENTE_HASTA = @hasta
        WHERE LISTA = @lista AND EMAIL = @email AND TIPO = @tipo;
    ELSE
        INSERT INTO mail.DESTINATARIO (LISTA, EMAIL, NOMBRE, TIPO, VIGENTE_DESDE, VIGENTE_HASTA)
        VALUES (@lista, @email, @nombre, @tipo, ISNULL(@desde, CAST(GETDATE() AS DATE)), @hasta);
END;
GO

CREATE OR ALTER PROCEDURE mail.sp_destinatario_baja
    @lista  VARCHAR(60),
    @email  VARCHAR(320),
    @tipo   VARCHAR(3) = NULL          -- NULL = en todos los tipos de esa lista
AS
BEGIN
    SET NOCOUNT ON;
    UPDATE mail.DESTINATARIO
    SET ACTIVO = 0, VIGENTE_HASTA = CAST(GETDATE() AS DATE)
    WHERE LISTA = @lista AND EMAIL = LOWER(LTRIM(RTRIM(@email))) AND (@tipo IS NULL OR TIPO = @tipo);
    IF @@ROWCOUNT = 0
        THROW 50061, 'El correo no está en esa lista.', 1;
END;
GO

/* Tabla HTML a partir de un arreglo JSON de objetos (una columna por llave), con los valores escapados.
   La usan el correo de hallazgos y el de archivos listos. Colores del diseño de correos: encabezado
   morado BanBajío #583b95 (el del sitio bb.com.mx), bordes grises #e2e8f0. */
CREATE OR ALTER FUNCTION mail.fn_tabla_html (@tabla_json NVARCHAR(MAX))
RETURNS NVARCHAR(MAX)
AS
BEGIN
    DECLARE @th NVARCHAR(MAX), @tr NVARCHAR(MAX);
    IF ISJSON(@tabla_json) = 0 OR LEFT(LTRIM(@tabla_json), 1) <> N'[' RETURN N'';
    SELECT @th = STRING_AGG(CAST(N'<th style="padding:10px 12px;background-color:#583b95;color:#ffffff;text-align:left;font-size:13px;font-weight:600;border:1px solid #583b95">'
                 + REPLACE(REPLACE(REPLACE([key], N'&', N'&amp;'), N'<', N'&lt;'), N'>', N'&gt;') + N'</th>' AS NVARCHAR(MAX)), N'')
    FROM OPENJSON(JSON_QUERY(@tabla_json, '$[0]'));
    SELECT @tr = STRING_AGG(CAST(N'<tr>' + c.TD + N'</tr>' AS NVARCHAR(MAX)), N'') WITHIN GROUP (ORDER BY CAST(r.[key] AS INT))
    FROM OPENJSON(@tabla_json) r
    CROSS APPLY (SELECT STRING_AGG(CAST(N'<td style="padding:10px 12px;color:#334155;font-size:13px;border:1px solid #e2e8f0">'
                     + REPLACE(REPLACE(REPLACE(ISNULL(v.[value], N''), N'&', N'&amp;'), N'<', N'&lt;'), N'>', N'&gt;') + N'</td>' AS NVARCHAR(MAX)), N'') AS TD
                 FROM OPENJSON(r.[value]) v) c
    WHERE r.[type] = 5;
    IF @th IS NULL RETURN N'';
    RETURN N'<table class="datos" border="0" cellpadding="0" cellspacing="0" width="100%" style="border-collapse:collapse;background-color:#ffffff;font-family:Segoe UI, Arial, sans-serif;font-size:13px;margin:10px 0"><tr>' + @th + N'</tr>' + ISNULL(@tr, N'') + N'</table>';
END;
GO

/* Correo de hallazgos: avisa al equipo de asignaciones (plantilla HALLAZGO_486,
   lista ASIGNACIONES_486) lo que Banbaj encontró y no pudo resolver solo: un retiro que supera el
   tope y se vuelve manual, un arribo a CYBER o un cierre de retiro que falló.
   El correo dice qué pasó, trae una tabla con el detalle (@tabla_json: arreglo de objetos, una
   columna por llave) y qué hacer. El mismo hallazgo no se repite en la misma corrida.
   Queda registro en ops.BITACORA (paso HALLAZGO). */
CREATE OR ALTER PROCEDURE mail.sp_hallazgo
    @id_corrida  INT,
    @tipo        NVARCHAR(100),             -- título corto (va en el asunto)
    @detalle     NVARCHAR(4000),            -- qué pasó
    @accion      NVARCHAR(4000) = NULL,     -- qué hacer
    @tabla_json  NVARCHAR(MAX)  = NULL,     -- [{"Segmento":"TDC","A retirar":"120"}, …]
    @solo_prueba BIT            = 0
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @cliente VARCHAR(10), @proceso VARCHAR(10), @tabla NVARCHAR(MAX) = N'',
            @json NVARCHAR(MAX), @clave NVARCHAR(400) = LEFT(CONCAT(@tipo, N': ', @detalle), 400);
    SELECT @cliente = CLIENTE, @proceso = PROCESO FROM ops.CORRIDA WHERE ID_CORRIDA = @id_corrida;
    SET @cliente = ISNULL(@cliente, '486');

    IF @solo_prueba = 0 AND EXISTS (SELECT 1 FROM ops.BITACORA WHERE ID_CORRIDA = @id_corrida AND PASO = 'HALLAZGO' AND MENSAJE = @clave)
        RETURN 0;

    SET @tabla = mail.fn_tabla_html(@tabla_json);

    SET @json = (SELECT @tipo AS TIPO, @detalle AS DETALLE, ISNULL(@accion, N'Revisar la bitácora de la corrida.') AS ACCION,
                        ISNULL(@proceso, N'') AS PROCESO, @tabla AS HTML_TABLA
                 FOR JSON PATH, WITHOUT_ARRAY_WRAPPER);
    IF @solo_prueba = 0 EXEC ops.sp_log @id_corrida, 'HALLAZGO', 'AVISO', NULL, @clave;
    EXEC mail.sp_enviar @plantilla = 'HALLAZGO_486', @id_corrida = @id_corrida, @valores = @json, @solo_prueba = @solo_prueba;
    RETURN 0;
END;
GO

/* =====================================================================
   Correos que no salieron (p. ej. reiniciaron el servidor de correo)
   ---------------------------------------------------------------------
   Fallido = sp_send_dbmail dio error (ESTATUS ERROR) o Database Mail lo dejó
   como "failed" (msdb.dbo.sysmail_allitems), y no se ha reenviado.
   ops.sp_correos_fallidos  lista los fallidos; con @marcar = 1 solo los que no
                            se han avisado y los marca (paso 5 del job).
   ops.sp_reenviar_correos  los vuelve a mandar, a mano, con el mismo asunto,
                            cuerpo, destinatarios y adjuntos:
     EXEC ops.sp_reenviar_correos;                          -- los fallidos de hoy
     EXEC ops.sp_reenviar_correos @desde = '2026-12-10 08:00';
     EXEC ops.sp_reenviar_correos @id_envio = 1234;         -- uno (aunque no haya fallado)
     EXEC ops.sp_reenviar_correos @solo_ver = 1;            -- solo enlista
   ===================================================================== */
CREATE OR ALTER PROCEDURE ops.sp_correos_fallidos
    @desde  DATETIME2(0)   = NULL,          -- NULL = hoy
    @marcar BIT            = 0,
    @n      INT            = NULL OUTPUT,
    @lista  NVARCHAR(2000) = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET @desde = ISNULL(@desde, CAST(CAST(GETDATE() AS DATE) AS DATETIME2(0)));
    DECLARE @f TABLE (ID BIGINT PRIMARY KEY);
    INSERT INTO @f (ID)
    SELECT e.ID FROM mail.ENVIO e
    WHERE e.FECHA >= @desde AND e.REENVIADO_EN IS NULL AND e.ESTATUS IN ('ENVIADO', 'ERROR')
      AND (@marcar = 0 OR e.AVISADO = 0)
      AND NOT (e.REENVIO_DE IS NOT NULL AND e.ESTATUS = 'ERROR')            -- un reenvío que falló: se reintenta desde el original
      AND ISNULL(e.ASUNTO, N'') NOT LIKE N'%Correos sin enviar%'             -- el propio aviso de fallas no se vuelve a avisar
      AND (e.ESTATUS = 'ERROR'
           OR EXISTS (SELECT 1 FROM msdb.dbo.sysmail_allitems m WHERE m.mailitem_id = e.MAILITEM_ID AND m.sent_status = 'failed'));
    SET @n = (SELECT COUNT(*) FROM @f);
    SELECT @lista = LEFT(STRING_AGG(CAST(CONCAT(N'#', e.ID, N' ', e.PLANTILLA, N' (', CONVERT(CHAR(5), e.FECHA, 108), N')') AS NVARCHAR(MAX)), N', '), 2000)
    FROM mail.ENVIO e JOIN @f f ON f.ID = e.ID;
    IF @marcar = 1
        UPDATE e SET AVISADO = 1 FROM mail.ENVIO e JOIN @f f ON f.ID = e.ID;
    ELSE
        SELECT e.ID AS ID_ENVIO, e.FECHA, e.PLANTILLA, e.ID_CORRIDA, e.ASUNTO, e.PARA, e.ESTATUS,
               ISNULL(e.ERROR, (SELECT TOP (1) l.description FROM msdb.dbo.sysmail_event_log l WHERE l.mailitem_id = e.MAILITEM_ID ORDER BY l.log_id DESC)) AS ERROR
        FROM mail.ENVIO e JOIN @f f ON f.ID = e.ID ORDER BY e.ID;
END;
GO

CREATE OR ALTER PROCEDURE ops.sp_reenviar_correos
    @id_envio BIGINT       = NULL,          -- uno en específico (aunque no haya fallado)
    @desde    DATETIME2(0) = NULL,          -- los fallidos desde esa hora (NULL = hoy)
    @solo_ver BIT          = 0
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @ids TABLE (ID BIGINT PRIMARY KEY);
    IF @id_envio IS NOT NULL
        INSERT INTO @ids (ID) SELECT ID FROM mail.ENVIO WHERE ID = @id_envio;
    ELSE
    BEGIN
        DECLARE @l TABLE (ID_ENVIO BIGINT, FECHA DATETIME2(0), PLANTILLA VARCHAR(60), ID_CORRIDA INT, ASUNTO NVARCHAR(255), PARA NVARCHAR(MAX), ESTATUS VARCHAR(15), ERROR NVARCHAR(4000));
        INSERT INTO @l EXEC ops.sp_correos_fallidos @desde = @desde;
        INSERT INTO @ids (ID) SELECT ID_ENVIO FROM @l;
    END;
    IF @solo_ver = 1
    BEGIN
        SELECT e.ID AS ID_ENVIO, e.FECHA, e.PLANTILLA, e.ID_CORRIDA, e.ASUNTO, e.PARA, e.ESTATUS, e.ERROR
        FROM mail.ENVIO e JOIN @ids i ON i.ID = e.ID ORDER BY e.ID;
        RETURN;
    END;
    DECLARE @id BIGINT, @para NVARCHAR(MAX), @cc NVARCHAR(MAX), @cco NVARCHAR(MAX), @asunto NVARCHAR(255), @cuerpo NVARCHAR(MAX),
            @adj NVARCHAR(MAX), @perfil SYSNAME, @imp VARCHAR(6), @mid INT, @mid_ant INT, @corr INT, @pl VARCHAR(60), @nuevo BIGINT,
            @err NVARCHAR(4000), @ok INT = 0, @mal INT = 0, @msg NVARCHAR(400);
    DECLARE cr CURSOR LOCAL FAST_FORWARD FOR SELECT ID FROM @ids ORDER BY ID;
    OPEN cr; FETCH NEXT FROM cr INTO @id;
    WHILE @@FETCH_STATUS = 0
    BEGIN
        SELECT @para = e.PARA, @cc = e.CC, @cco = e.CCO, @asunto = e.ASUNTO, @adj = e.ADJUNTOS, @mid_ant = e.MAILITEM_ID,
               @corr = e.ID_CORRIDA, @pl = e.PLANTILLA, @cuerpo = e.CUERPO, @imp = ISNULL(e.IMPORTANCIA, 'Normal'),
               @perfil = ISNULL(e.PERFIL, (SELECT TOP (1) PERFIL_DBMAIL FROM mail.PLANTILLA WHERE CODIGO = e.PLANTILLA))
        FROM mail.ENVIO e WHERE e.ID = @id;
        /* Envíos de antes de guardar el cuerpo: se toma de Database Mail */
        IF @cuerpo IS NULL AND @mid_ant IS NOT NULL
            SELECT @cuerpo = m.body, @imp = ISNULL(m.importance, @imp), @perfil = ISNULL(@perfil, p.name)
            FROM msdb.dbo.sysmail_allitems m LEFT JOIN msdb.dbo.sysmail_profile p ON p.profile_id = m.profile_id
            WHERE m.mailitem_id = @mid_ant;
        SET @nuevo = NULL; SET @mid = NULL;
        IF @cuerpo IS NULL
        BEGIN
            SET @mal += 1;
            SET @msg = CONCAT(N'Reenvío del correo #', @id, N' (', @pl, N'): no se encontró el cuerpo');
            IF @corr IS NOT NULL EXEC ops.sp_log @corr, 'CORREO REENVIO', 'ERROR', NULL, @msg;
        END
        ELSE
        BEGIN
            BEGIN TRY
                EXEC msdb.dbo.sp_send_dbmail @profile_name = @perfil, @recipients = @para, @copy_recipients = @cc, @blind_copy_recipients = @cco,
                     @subject = @asunto, @body = @cuerpo, @body_format = 'HTML', @importance = @imp, @file_attachments = @adj, @mailitem_id = @mid OUTPUT;
                INSERT INTO mail.ENVIO (ID_CORRIDA, PLANTILLA, PARA, CC, CCO, ASUNTO, ADJUNTOS, MAILITEM_ID, ESTATUS, CUERPO, PERFIL, IMPORTANCIA, REENVIO_DE)
                VALUES (@corr, @pl, @para, @cc, @cco, @asunto, @adj, @mid, 'ENVIADO', @cuerpo, @perfil, @imp, @id);
                SET @nuevo = SCOPE_IDENTITY();
                UPDATE mail.ENVIO SET REENVIADO_EN = @nuevo WHERE ID = @id;
                SET @ok += 1;
                SET @msg = CONCAT(N'Correo #', @id, N' (', @pl, N') reenviado como #', @nuevo);
                IF @corr IS NOT NULL EXEC ops.sp_log @corr, 'CORREO REENVIO', 'OK', NULL, @msg;
            END TRY
            BEGIN CATCH
                SET @err = ERROR_MESSAGE();
                SET @mal += 1;
                INSERT INTO mail.ENVIO (ID_CORRIDA, PLANTILLA, PARA, CC, CCO, ASUNTO, ADJUNTOS, ESTATUS, ERROR, CUERPO, PERFIL, IMPORTANCIA, REENVIO_DE, AVISADO)
                VALUES (@corr, @pl, @para, @cc, @cco, @asunto, @adj, 'ERROR', @err, @cuerpo, @perfil, @imp, @id, 1);
                SET @msg = LEFT(CONCAT(N'Reenvío del correo #', @id, N' (', @pl, N') con error: ', @err), 400);
                IF @corr IS NOT NULL EXEC ops.sp_log @corr, 'CORREO REENVIO', 'ERROR', NULL, @msg;
            END CATCH;
        END;
        FETCH NEXT FROM cr INTO @id;
    END;
    CLOSE cr; DEALLOCATE cr;
    SELECT @ok AS REENVIADOS, @mal AS CON_ERROR,
           CASE WHEN @ok + @mal = 0 THEN N'No hay correos que reenviar' WHEN @mal = 0 THEN N'Listo' ELSE N'Revisa los que dieron error (Database Mail sigue sin poder mandar o falta el cuerpo)' END AS RESULTADO;
END;
GO
