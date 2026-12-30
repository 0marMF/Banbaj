USE [BNABAJ_486];   -- base del 486 (si la instalas con otro nombre, cámbialo aquí)
GO
/* =====================================================================
   Banbaj · 76 Arribo automático a CYBER de teléfonos y correos
   ---------------------------------------------------------------------
   El operador solo sube los archivos de ancho fijo con el cargador de CYBER
   (SCBSDOS, SCBTEL, gescar). Lo demás lo hace SQL Server por el servidor
   vinculado [CYBER], sin sqlldr ni scripts a mano:

   Orden:
     1. Asignaciones sube el SCBSDOS. Saldos arriba (DMHOSTUP del día = cuentas del SCBSDOS) -> paso ARRIBO SALDOS:
        se escriben y avisan los gescar de nuevas, reasignadas y sin teléfono (este último sale de nuestros teléfonos:
        después de la depuración lo activo en CYBER es lo de ops.TELEFONO).
     2. Depuración de teléfonos, con la bandera de CYBER encendida (CYBER_BANDERA_TELEFONOS, 416). TEL_DEPURACION:
          DIFERENCIA = baja la foto de PHONE de las cuentas activas, la compara aquí con nuestros teléfonos y a
                       CYBER solo sube lo que cambia (RCVRY.JSP_TAB_TEL_DEPURA_486: I inactivar, A activar, N nuevo);
                       si cuadra, ejecuta JSP_TELEFONOS_DEPURA_486. El SCBTEL lleva solo los nuevos.
          ACTUAL     = remesa completa (RCVRY.JSP_TAB_TEL_REMESA_486) y JSP_TEL_REMESA_486_BANBAJ.
        Se apaga la bandera, se escribe el SCBTEL (si hay nuevos) y se avisa a asignaciones que ya lo puede subir.
     3. Depuración de correos (con la de teléfonos OK): correos nuevos en ADDRESS, bandera 416,
        remesa y JSP_CORREOS_486_BANBAJ, bandera apagada.
     4. Asignaciones sube el SCBTEL: los nuevos llegan a PHONE_G1.
     5. Blanqueo de status y confirmación de la asignación (ops.sp_arribo_posterior).

   ops.sp_arribo_automatico lo llama el job (ops.sp_diario_486) cada 30 minutos
   cuando la asignación del día ya terminó. Cada proceso corre una sola vez por
   corrida; si falla, queda ERROR en la bitácora y no se reintenta solo:
   se avisa al equipo de asignaciones (HALLAZGO_486), se corrige y se corre a mano con
   EXEC ops.sp_arribar_cyber <corrida>, '<CORREOS|TELEFONOS>';  o  EXEC ops.sp_arribo_gescar_sintel <corrida>;
   La detección compara contra lo pendiente (ops.sp_arribo_base), así funciona aunque no haya cuentas nuevas.
   ===================================================================== */
SET NOCOUNT ON;
GO

/* Ejecuta en CYBER un script de ops.CYBER_SCRIPT, en bloques PL/SQL.
   EXIT se omite; TRUNCATE va con EXECUTE IMMEDIATE; EXECUTE x se vuelve llamada. */
CREATE OR ALTER PROCEDURE ops.sp_cyber_ejecutar
    @id_corrida   INT,
    @script       VARCHAR(40),
    @solo_mostrar BIT = 0,
    @sentencias   INT = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @cliente VARCHAR(10) = (SELECT CLIENTE FROM ops.CORRIDA WHERE ID_CORRIDA = @id_corrida);
    DECLARE @srv SYSNAME = ISNULL(cfg.fn_param(@cliente, 'CYBER_LINKED_SERVER'), 'CYBER'),
            @tam INT = ISNULL(TRY_CONVERT(INT, cfg.fn_param(@cliente, 'CYBER_SENTENCIAS_POR_BLOQUE')), 200),
            @b NVARCHAR(MAX), @x NVARCHAR(400), @i INT, @msg NVARCHAR(4000);

    SELECT ROW_NUMBER() OVER (ORDER BY NUM) AS RN,
           CASE WHEN UPPER(t.S) LIKE N'TRUNCATE %' THEN N'EXECUTE IMMEDIATE ''' + REPLACE(t.S, N'''', N'''''') + N''''
                WHEN UPPER(t.S) LIKE N'EXECUTE %' THEN LTRIM(SUBSTRING(t.S, 9, 4000))
                WHEN UPPER(t.S) LIKE N'EXEC %' THEN LTRIM(SUBSTRING(t.S, 6, 4000))
                ELSE t.S END + N';' AS S
    INTO #s
    FROM ops.CYBER_SCRIPT c
    CROSS APPLY (SELECT LTRIM(RTRIM(REPLACE(REPLACE(c.SENTENCIA, NCHAR(13), N''), NCHAR(10), N' '))) AS S0) a
    CROSS APPLY (SELECT CASE WHEN RIGHT(a.S0, 1) = N';' THEN RTRIM(LEFT(a.S0, LEN(a.S0) - 1)) ELSE a.S0 END AS S) t
    WHERE c.ID_CORRIDA = @id_corrida AND c.SCRIPT = @script
      AND UPPER(t.S) NOT IN (N'EXIT', N'COMMIT', N'') ;
    SET @sentencias = @@ROWCOUNT;
    IF @sentencias = 0 RETURN;

    SELECT (RN - 1) / @tam AS BLOQUE,
           N'BEGIN ' + STRING_AGG(CAST(S AS NVARCHAR(MAX)), N' ') WITHIN GROUP (ORDER BY RN) + N' COMMIT; END;' AS PLSQL
    INTO #b FROM #s GROUP BY (RN - 1) / @tam;

    IF @solo_mostrar = 1
    BEGIN
        SELECT @script AS SCRIPT, BLOQUE, PLSQL FROM #b ORDER BY BLOQUE;
        RETURN;
    END;
    /* Corrida sin CYBER (@sin_cyber = 1): no se escribe nada en CYBER; solo queda en la bitácora */
    IF ops.fn_corrida_sin_cyber(@id_corrida) = 1
    BEGIN
        SET @msg = CONCAT(@script, N': ', @sentencias, N' sentencias NO ejecutadas en CYBER (corrida sin CYBER, @sin_cyber = 1). ',
                          N'Para subirlas después: UPDATE ops.CORRIDA SET SIN_CYBER = 0 WHERE ID_CORRIDA = ', @id_corrida, N'; y repetir el paso.');
        EXEC ops.sp_log @id_corrida, 'CYBER EJECUTA', 'AVISO', @sentencias, @msg;
        RETURN;
    END;
    /* Pruebas de entorno: con CYBER_SOLO_LECTURA = 1 no se escribe nada en CYBER; solo queda en la bitácora */
    IF ISNULL(cfg.fn_param(@cliente, 'CYBER_SOLO_LECTURA'), '0') = '1'
    BEGIN
        SET @msg = CONCAT(@script, N': ', @sentencias, N' sentencias NO ejecutadas en CYBER (CYBER_SOLO_LECTURA = 1, modo de prueba)');
        EXEC ops.sp_log @id_corrida, 'CYBER EJECUTA', 'AVISO', @sentencias, @msg;
        RETURN;
    END;
    IF NOT EXISTS (SELECT 1 FROM sys.servers WHERE name = @srv)
    BEGIN
        SET @msg = CONCAT(N'No existe el servidor vinculado ', @srv, N'.');
        THROW 50823, @msg, 1;
    END;
    SET @x = N'EXEC (@b) AT ' + QUOTENAME(@srv) + N';';
    /* Si un bloque falla, la bitácora dice cuál, cuántas sentencias ya quedaron en CYBER y el inicio del bloque
       (el diagnóstico lo muestra en la sección CYBER). Cada bloque hace su COMMIT: los anteriores ya quedaron. */
    DECLARE @nb INT, @tot_b INT = (SELECT COUNT(*) FROM #b), @err_b NVARCHAR(4000);
    DECLARE cb CURSOR LOCAL FAST_FORWARD FOR SELECT BLOQUE, PLSQL FROM #b ORDER BY BLOQUE;
    OPEN cb; FETCH NEXT FROM cb INTO @nb, @b;
    WHILE @@FETCH_STATUS = 0
    BEGIN
        BEGIN TRY
            EXEC sp_executesql @x, N'@b NVARCHAR(MAX)', @b = @b;
        END TRY
        BEGIN CATCH
            SET @err_b = LEFT(CONCAT(@script, N': falló el bloque ', @nb + 1, N' de ', @tot_b, N' (sentencias ', @nb * @tam + 1, N' a ',
                                     IIF((@nb + 1) * @tam > @sentencias, @sentencias, (@nb + 1) * @tam), N' de ', @sentencias, N'; ya quedaron ', @nb * @tam,
                                     N'). Error: ', ERROR_MESSAGE(), N' · Inicio del bloque: ', LEFT(@b, 300)), 4000);
            IF XACT_STATE() <> -1 EXEC ops.sp_log @id_corrida, 'CYBER EJECUTA', 'ERROR', @nb, @err_b;
            CLOSE cb; DEALLOCATE cb;
            THROW;
        END CATCH;
        FETCH NEXT FROM cb INTO @nb, @b;
    END;
    CLOSE cb; DEALLOCATE cb;
    SET @msg = CONCAT(@script, N': ', @sentencias, N' sentencias en CYBER');
    EXEC ops.sp_log @id_corrida, 'CYBER EJECUTA', 'OK', @sentencias, @msg;
END;
GO

/* Arma como script los INSERT de la remesa (lo que hacía sqlldr con sub_mst.TXT o sub_mail.TXT).
   Las columnas de la tabla de CYBER van en CYBER_REMESA_TEL_COLUMNAS / CYBER_REMESA_MAIL_COLUMNAS,
   en el orden CUENTA, AREA, TELEFONO, TIPOTEL (teléfonos) o CUENTA, CORREO (correos). */
CREATE OR ALTER PROCEDURE ops.sp_cyber_remesa
    @id_corrida INT,
    @que        VARCHAR(10),          -- TEL / MAIL
    @filas      INT = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @cliente VARCHAR(10) = (SELECT CLIENTE FROM ops.CORRIDA WHERE ID_CORRIDA = @id_corrida);
    DECLARE @cols NVARCHAR(400), @n INT, @tabla NVARCHAR(200), @script VARCHAR(40);
    IF @que NOT IN ('TEL', 'MAIL') THROW 50760, '@que debe ser TEL o MAIL.', 1;

    IF @que = 'TEL'
        SELECT @tabla = N'RCVRY.JSP_TAB_TEL_REMESA_486', @script = 'TEL_REMESA',
               @cols = ISNULL(cfg.fn_param(@cliente, 'CYBER_REMESA_TEL_COLUMNAS'), N'CUENTA,AREA,TELEFONO,TIPOTEL');
    ELSE
        SELECT @tabla = N'RCVRY.JSP_TAB_MAIL_REMESA_486', @script = 'MAIL_REMESA',
               @cols = ISNULL(cfg.fn_param(@cliente, 'CYBER_REMESA_MAIL_COLUMNAS'), N'CUENTA,CORREO');
    IF @cols LIKE N'%[^A-Za-z0-9_, ]%' THROW 50761, 'Columnas de la remesa inválidas.', 1;
    SET @n = (SELECT COUNT(*) FROM STRING_SPLIT(@cols, N',') WHERE LTRIM(value) <> N'');
    IF @n NOT BETWEEN 2 AND CASE WHEN @que = 'TEL' THEN 4 ELSE 2 END THROW 50762, 'Número de columnas de la remesa inválido.', 1;
    SET @cols = REPLACE(@cols, N' ', N'');

    DELETE FROM ops.CYBER_SCRIPT WHERE ID_CORRIDA = @id_corrida AND SCRIPT = @script;
    IF @que = 'TEL'
        INSERT INTO ops.CYBER_SCRIPT (ID_CORRIDA, SCRIPT, NUM, SENTENCIA)
        SELECT @id_corrida, @script, ROW_NUMBER() OVER (ORDER BY CUENTA2, TIPOTEL, AREA, TELEFONO),
               CONCAT(N'INSERT INTO ', @tabla, N' (', @cols, N') VALUES (''', REPLACE(CUENTA2, '''', ''''''), N''', ''', AREA, N''', ''', TELEFONO, N''''
                      , CASE WHEN @n = 4 THEN CONCAT(N', ''', TIPOTEL, N'''') ELSE N'' END, N');')
        FROM ops.TELEFONO WHERE ID_CORRIDA = @id_corrida;
    ELSE
        INSERT INTO ops.CYBER_SCRIPT (ID_CORRIDA, SCRIPT, NUM, SENTENCIA)
        SELECT @id_corrida, @script, ROW_NUMBER() OVER (ORDER BY CUENTA2, CORREO),
               CONCAT(N'INSERT INTO ', @tabla, N' (', @cols, N') VALUES (''', REPLACE(CUENTA2, '''', ''''''), N''', ''', REPLACE(CORREO, '''', ''''''), N''');')
        FROM ops.CORREO WHERE ID_CORRIDA = @id_corrida;
    SET @filas = @@ROWCOUNT;
END;
GO

/* ops.sp_tel_nuevos ya no se usa (los nuevos los calcula ops.sp_tel_depura_calcular): se borra en servidores que lo tengan */
DROP PROCEDURE IF EXISTS ops.sp_tel_nuevos;
GO

/* Depuración de teléfonos por diferencia (TEL_DEPURACION = DIFERENCIA). Corre con la bandera ya encendida:
   1. Baja de CYBER la foto de PHONE de las cuentas activas del 486 (activos e inactivos) a stg.CYBER_PHONE_FOTO.
   2. La compara con nuestros teléfonos (ops.TELEFONO) y deja en ops.TEL_DEPURA solo lo que cambia:
        I = activo en CYBER y no está en nuestro archivo · A = inactivo en CYBER y sí está · N = no existe en PHONE.
      Lo de gestores de queja (TEL_GESTORES_QUEJA) no se toca.
   3. Marca NUEVO en ops.TELEFONO, vuelve a generar el SCBTEL solo con los nuevos y deja en ops.ARRIBO_PENDIENTE los
      teléfonos que el arribo espera ver en PHONE_G1.
   4. Arma los scripts: TEL_BORRA vacía RCVRY.JSP_TAB_TEL_DEPURA_486, TEL_DEPURA la llena y TEL_ACTUALIZA llama al store
      con la bandera, los renglones esperados y los teléfonos de queja (para el validador).
   Si se inactivaría más de TEL_DEPURA_MAX_INACTIVAR_PCT % de los activos de la foto, se detiene sin tocar CYBER.
   Lo que un gestor agregue entre la foto y el store se queda activo hasta la siguiente asignación.
   @sin_bajar = 1 usa lo que ya esté en stg.CYBER_PHONE_FOTO (pruebas). */
CREATE OR ALTER PROCEDURE ops.sp_tel_depura_calcular
    @id_corrida INT,
    @sin_bajar  BIT = 0,
    @cambios    INT = NULL OUTPUT,
    @nuevos     INT = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @cliente VARCHAR(10) = (SELECT CLIENTE FROM ops.CORRIDA WHERE ID_CORRIDA = @id_corrida);
    DECLARE @srv SYSNAME = ISNULL(cfg.fn_param(@cliente, 'CYBER_LINKED_SERVER'), 'CYBER'),
            @queja NVARCHAR(400) = ISNULL(NULLIF(cfg.fn_param(@cliente, 'TEL_GESTORES_QUEJA'), N''), N'HOMS,HPHPI,BLACK,ZZZTE'),
            @max DECIMAL(5,2) = ISNULL(TRY_CONVERT(DECIMAL(5,2), cfg.fn_param(@cliente, 'TEL_DEPURA_MAX_INACTIVAR_PCT')), 30),
            @proc NVARCHAR(200) = ISNULL(NULLIF(cfg.fn_param(@cliente, 'CYBER_PROC_TEL_DEPURA'), N''), N'RCVRY.JSP_TELEFONOS_DEPURA_486'),
            @bandera VARCHAR(10) = ISNULL(NULLIF(LTRIM(RTRIM(cfg.fn_param(@cliente, 'CYBER_BANDERA_TELEFONOS'))), N''), '416'),
            @q NVARCHAR(MAX), @sql NVARCHAR(MAX), @msg NVARCHAR(4000),
            @foto INT, @activos INT, @i INT, @a INT, @quejas INT, @total INT;
    IF @cliente IS NULL OR @cliente LIKE '%[^0-9]%' THROW 50778, 'Indica una corrida válida.', 1;
    IF @proc LIKE N'%[^A-Za-z0-9_.]%' OR @bandera LIKE '%[^0-9]%'
        THROW 50778, 'CYBER_PROC_TEL_DEPURA (solo letras, números, punto y _) o CYBER_BANDERA_TELEFONOS (numérico) inválidos.', 1;

    /* 1. Foto de PHONE */
    IF @sin_bajar = 0
    BEGIN
        IF NOT EXISTS (SELECT 1 FROM sys.servers WHERE name = @srv)
        BEGIN
            SET @msg = CONCAT(N'No existe el servidor vinculado ', @srv, N'.');
            THROW 50777, @msg, 1;
        END;
        TRUNCATE TABLE stg.CYBER_PHONE_FOTO;
        SET @q = N'select p.PHACCT, p.PHAREACODE, p.PHPHONE, p.PHSTATUS, p.PHSTCOLLID from RCVRY.phone p '
               + N'join RCVRY.delqmst d on d.DMACCTG = p.PHACCTG and d.DMACCT = p.PHACCT '
               + N'where d.DMACCTG = ''1'' and d.DMCOMPANY = ''' + @cliente + N''' and d.DMSTATUS is null';
        SET @sql = N'INSERT INTO stg.CYBER_PHONE_FOTO (CUENTA, AREA, TELEFONO, ESTATUS, GESTOR) EXEC (N''' + REPLACE(@q, N'''', N'''''') + N''') AT ' + QUOTENAME(@srv) + N';';
        EXEC (@sql);
    END;

    /* 2. Un renglón por teléfono de la foto con lo que hay de él en CYBER */
    SELECT k.CUENTA, k.AREA, k.TELEFONO,
           MAX(CASE WHEN q.G IS NULL AND k.ESTATUS = N'A' THEN 1 ELSE 0 END) AS ACT_LIBRE,
           MAX(CASE WHEN q.G IS NULL AND k.ESTATUS = N'I' THEN 1 ELSE 0 END) AS INA_LIBRE,
           MAX(CASE WHEN k.ESTATUS = N'A' THEN 1 ELSE 0 END) AS ACTIVO,
           MAX(CASE WHEN q.G IS NOT NULL THEN 1 ELSE 0 END) AS QUEJA
    INTO #f
    FROM stg.CYBER_PHONE_FOTO f
    CROSS APPLY (SELECT LEFT(LTRIM(RTRIM(f.CUENTA)), 28) AS CUENTA, LEFT(ISNULL(LTRIM(RTRIM(f.AREA)), N''), 10) AS AREA,
                        LEFT(ISNULL(LTRIM(RTRIM(f.TELEFONO)), N''), 20) AS TELEFONO, UPPER(LTRIM(RTRIM(f.ESTATUS))) AS ESTATUS) k
    OUTER APPLY (SELECT TOP (1) 1 AS G FROM STRING_SPLIT(@queja, N',') s
                 WHERE UPPER(LTRIM(RTRIM(s.value))) = UPPER(LTRIM(RTRIM(f.GESTOR))) AND LTRIM(RTRIM(s.value)) <> N'') q
    WHERE NULLIF(k.CUENTA, N'') IS NOT NULL AND k.TELEFONO <> N''
    GROUP BY k.CUENTA, k.AREA, k.TELEFONO;
    CREATE UNIQUE CLUSTERED INDEX IX ON #f (CUENTA, AREA, TELEFONO);

    DELETE FROM ops.TEL_DEPURA WHERE ID_CORRIDA = @id_corrida;
    INSERT INTO ops.TEL_DEPURA (ID_CORRIDA, CUENTA2, AREA, TELEFONO, ACCION)
    SELECT @id_corrida, f.CUENTA, f.AREA, f.TELEFONO, 'I'
    FROM #f f
    WHERE f.ACT_LIBRE = 1
      AND NOT EXISTS (SELECT 1 FROM ops.TELEFONO t WHERE t.ID_CORRIDA = @id_corrida AND t.CUENTA2 = f.CUENTA AND t.AREA = f.AREA AND t.TELEFONO = f.TELEFONO);
    INSERT INTO ops.TEL_DEPURA (ID_CORRIDA, CUENTA2, AREA, TELEFONO, ACCION)
    SELECT @id_corrida, t.CUENTA2, t.AREA, t.TELEFONO, CASE WHEN f.CUENTA IS NULL THEN 'N' ELSE 'A' END
    FROM ops.TELEFONO t
    LEFT JOIN #f f ON f.CUENTA = t.CUENTA2 AND f.AREA = t.AREA AND f.TELEFONO = t.TELEFONO
    WHERE t.ID_CORRIDA = @id_corrida AND (f.CUENTA IS NULL OR (f.INA_LIBRE = 1 AND f.ACTIVO = 0));

    SELECT @i = ISNULL(SUM(CASE WHEN ACCION = 'I' THEN 1 ELSE 0 END), 0), @a = ISNULL(SUM(CASE WHEN ACCION = 'A' THEN 1 ELSE 0 END), 0),
           @nuevos = ISNULL(SUM(CASE WHEN ACCION = 'N' THEN 1 ELSE 0 END), 0), @cambios = COUNT(*)
    FROM ops.TEL_DEPURA WHERE ID_CORRIDA = @id_corrida;
    SELECT @foto = COUNT(*), @activos = ISNULL(SUM(ACT_LIBRE), 0) FROM #f;
    SET @total = (SELECT COUNT(*) FROM ops.TELEFONO WHERE ID_CORRIDA = @id_corrida);
    SET @quejas = (SELECT COUNT(*) FROM ops.TELEFONO t JOIN #f f ON f.CUENTA = t.CUENTA2 AND f.AREA = t.AREA AND f.TELEFONO = t.TELEFONO
                   WHERE t.ID_CORRIDA = @id_corrida AND f.QUEJA = 1);
    SET @msg = CONCAT(N'Foto de PHONE en CYBER: ', @foto, N' teléfonos (', @activos, N' activos sin queja) · nuestro archivo: ', @total,
                      N' · a inactivar: ', @i, N' · a activar: ', @a, N' · nuevos (van en el SCBTEL): ', @nuevos,
                      N' · de queja sin tocar: ', @quejas, N' · renglones a CYBER: ', @cambios);

    /* Freno: una foto o un archivo incompletos inactivarían teléfonos buenos */
    IF @activos > 0 AND 100.0 * @i > @max * @activos
    BEGIN
        SET @msg = CONCAT(N'Se inactivarían ', @i, N' de ', @activos, N' teléfonos activos (más del ', @max,
                          N' % de TEL_DEPURA_MAX_INACTIVAR_PCT); no se toca CYBER. Revisar nuestro archivo de teléfonos y la foto. ', @msg);
        EXEC ops.sp_log @id_corrida, 'TEL DIFERENCIA', 'ERROR', @i, @msg;
        THROW 50779, @msg, 1;
    END;

    /* 3. Nuevos: SCBTEL solo con ellos y lo que el arribo espera ver en PHONE_G1 */
    UPDATE t SET NUEVO = CASE WHEN EXISTS (SELECT 1 FROM ops.TEL_DEPURA d WHERE d.ID_CORRIDA = t.ID_CORRIDA AND d.CUENTA2 = t.CUENTA2
                                                AND d.AREA = t.AREA AND d.TELEFONO = t.TELEFONO AND d.ACCION = 'N') THEN 1 ELSE 0 END
    FROM ops.TELEFONO t WHERE t.ID_CORRIDA = @id_corrida;
    DELETE FROM ops.ARRIBO_PENDIENTE WHERE ID_CORRIDA = @id_corrida AND TIPO = 'TELEFONO';
    INSERT INTO ops.ARRIBO_PENDIENTE (ID_CORRIDA, TIPO, CUENTA, AREA, TELEFONO)
    SELECT @id_corrida, 'TELEFONO', CUENTA2, AREA, TELEFONO FROM ops.TELEFONO WHERE ID_CORRIDA = @id_corrida AND NUEVO = 1;
    EXEC ops.sp_generar_salida @id_corrida, 'SCBTEL';

    /* 4. Scripts para CYBER */
    DELETE FROM ops.CYBER_SCRIPT WHERE ID_CORRIDA = @id_corrida AND SCRIPT = 'TEL_DEPURA';
    INSERT INTO ops.CYBER_SCRIPT (ID_CORRIDA, SCRIPT, NUM, SENTENCIA)
    SELECT @id_corrida, 'TEL_DEPURA', ROW_NUMBER() OVER (ORDER BY ACCION, CUENTA2, AREA, TELEFONO),
           CONCAT(N'INSERT INTO RCVRY.JSP_TAB_TEL_DEPURA_486 (CUENTA, AREA, TELEFONO, ACCION) VALUES (''', REPLACE(CUENTA2, '''', ''''''), N''', ''',
                  REPLACE(AREA, '''', ''''''), N''', ''', REPLACE(TELEFONO, '''', ''''''), N''', ''', ACCION, N''');')
    FROM ops.TEL_DEPURA WHERE ID_CORRIDA = @id_corrida;
    UPDATE ops.CYBER_SCRIPT SET SENTENCIA = N'TRUNCATE TABLE RCVRY.JSP_TAB_TEL_DEPURA_486;'
    WHERE ID_CORRIDA = @id_corrida AND SCRIPT = 'TEL_BORRA' AND NUM = 1;
    UPDATE ops.CYBER_SCRIPT SET SENTENCIA = CONCAT(N'EXECUTE ', @proc, N'(', @bandera, N', ', @cambios, N', ', @quejas, N');')
    WHERE ID_CORRIDA = @id_corrida AND SCRIPT = 'TEL_ACTUALIZA' AND NUM = 1;

    EXEC ops.sp_log @id_corrida, 'TEL DIFERENCIA', 'OK', @cambios, @msg;
END;
GO

/* Lo que quedó en CYBER tiene que tener los mismos renglones que lo que mandamos antes de ejecutar el store:
   con ACTUAL, RCVRY.JSP_TAB_TEL_REMESA_486 contra ops.TELEFONO (si no, JSP_TEL_REMESA_486_BANBAJ inactivaría teléfonos
   buenos); con DIFERENCIA (@depura = 1), RCVRY.JSP_TAB_TEL_DEPURA_486 contra ops.TEL_DEPURA.
   @conteo_cyber sirve para probar sin servidor vinculado. */
CREATE OR ALTER PROCEDURE ops.sp_tel_remesa_validar
    @id_corrida   INT,
    @conteo_cyber INT = NULL,
    @depura       BIT = 0
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @cliente VARCHAR(10) = (SELECT CLIENTE FROM ops.CORRIDA WHERE ID_CORRIDA = @id_corrida);
    DECLARE @srv SYSNAME = ISNULL(cfg.fn_param(@cliente, 'CYBER_LINKED_SERVER'), 'CYBER'), @nuestro INT, @archivo INT, @msg NVARCHAR(4000), @sql NVARCHAR(MAX),
            @tabla NVARCHAR(100) = CASE WHEN @depura = 1 THEN N'RCVRY.JSP_TAB_TEL_DEPURA_486' ELSE N'RCVRY.JSP_TAB_TEL_REMESA_486' END;
    SET @nuestro = CASE WHEN @depura = 1 THEN (SELECT COUNT(*) FROM ops.TEL_DEPURA WHERE ID_CORRIDA = @id_corrida)
                        ELSE (SELECT COUNT(*) FROM ops.TELEFONO WHERE ID_CORRIDA = @id_corrida) END;
    SET @archivo = CASE WHEN @depura = 1 THEN 0 ELSE (SELECT COUNT(*) FROM ops.SALIDA_LINEA WHERE ID_CORRIDA = @id_corrida AND ARCHIVO = 'TEL_SUBMST') END;
    IF @conteo_cyber IS NULL
    BEGIN
        CREATE TABLE #remesa (N INT);
        SET @sql = N'INSERT INTO #remesa (N) EXEC (N''select count(*) from ' + @tabla + N''') AT ' + QUOTENAME(@srv) + N';';
        EXEC (@sql);
        SET @conteo_cyber = (SELECT TOP (1) N FROM #remesa);
    END;
    SET @msg = CONCAT(@tabla, N': ', @conteo_cyber, CASE WHEN @depura = 1 THEN N' · cambios que mandamos: ' ELSE N' · nuestro archivo de teléfonos: ' END, @nuestro,
                      CASE WHEN @archivo > 0 AND @archivo <> @nuestro THEN CONCAT(N' (sub_mst.TXT: ', @archivo, N')') ELSE N'' END);
    IF ISNULL(@conteo_cyber, -1) <> @nuestro
    BEGIN
        SET @msg = CONCAT(N'Lo que quedó en CYBER no cuadra con lo que mandamos; no se ejecuta el store de teléfonos', 
                          CASE WHEN @depura = 1 THEN N'. ' ELSE N' (inactivaría teléfonos buenos). ' END, @msg);
        EXEC ops.sp_log @id_corrida, 'TEL REMESA VALIDADA', 'ERROR', @conteo_cyber, @msg;
        THROW 50776, @msg, 1;
    END;
    EXEC ops.sp_log @id_corrida, 'TEL REMESA VALIDADA', 'OK', @conteo_cyber, @msg;
END;
GO

/* Gescar de cuentas nuevas y reasignadas sin teléfono (ges486.prg). Sale de nuestros teléfonos: después de la
   depuración, lo activo en CYBER es lo de ops.TELEFONO (lo de gestores de queja no cuenta), así que no hay que esperar al
   SCBTEL. Se genera con la asignación y el job lo escribe junto con los gescar de nuevas y reasignadas al subir los saldos.
   A mano (vuelve a generar, escribe y avisa): EXEC ops.sp_arribo_gescar_sintel <corrida>;
   También escribe el de teléfonos erróneos nuevos (SCBACTH_TELERR.TXT), que espera a los saldos igual. */
CREATE OR ALTER PROCEDURE ops.sp_arribo_gescar_sintel
    @id_corrida INT
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @msg NVARCHAR(4000), @n INT;
    BEGIN TRY
        EXEC ops.sp_generar_salida @id_corrida, 'GESCAR_SINTEL';
        SET @n = (SELECT COUNT(*) FROM ops.SALIDA_LINEA WHERE ID_CORRIDA = @id_corrida AND ARCHIVO = 'GESCAR_SINTEL');
        SET @msg = CONCAT(N'Cuentas nuevas o reasignadas sin teléfono en nuestro archivo: ', @n);
        BEGIN TRY
            IF @n > 0
            BEGIN
                EXEC ops.sp_exportar_salidas @id_corrida, @solo = 'GESCAR_SINTEL';
                SET @msg += N' · SCBACTH_SINTEL.TXT escrito en la carpeta de la corrida';
                EXEC ops.sp_aviso_archivos @id_corrida, @solo = 'GESCAR_SINTEL';
            END;
        END TRY
        BEGIN CATCH
            SET @msg += CONCAT(N' · no se pudo escribir SCBACTH_SINTEL.TXT: ', ERROR_MESSAGE());
        END CATCH;
        EXEC ops.sp_log @id_corrida, 'GESCAR SIN TELEFONO', 'OK', @n, @msg;

        /* Teléfonos erróneos nuevos */
        EXEC ops.sp_generar_salida @id_corrida, 'GESCAR_TEL_ERRONEO';
        SET @n = (SELECT COUNT(*) FROM ops.SALIDA_LINEA WHERE ID_CORRIDA = @id_corrida AND ARCHIVO = 'GESCAR_TEL_ERRONEO');
        SET @msg = CONCAT(N'Teléfonos erróneos nuevos (no suben a CYBER): ', @n);
        BEGIN TRY
            IF @n > 0
            BEGIN
                EXEC ops.sp_exportar_salidas @id_corrida, @solo = 'GESCAR_TEL_ERRONEO';
                SET @msg += N' · SCBACTH_TELERR.TXT escrito en la carpeta de la corrida';
                EXEC ops.sp_aviso_archivos @id_corrida, @solo = 'GESCAR_TEL_ERRONEO';
            END;
        END TRY
        BEGIN CATCH
            SET @msg += CONCAT(N' · no se pudo escribir SCBACTH_TELERR.TXT: ', ERROR_MESSAGE());
        END CATCH;
        EXEC ops.sp_log @id_corrida, 'GESCAR TEL ERRONEO', 'OK', @n, @msg;
    END TRY
    BEGIN CATCH
        SET @msg = ERROR_MESSAGE();
        EXEC ops.sp_log @id_corrida, 'GESCAR SIN TELEFONO', 'ERROR', NULL, @msg;
        THROW;
    END CATCH;
END;
GO

/* Arribo a CYBER de correos o teléfonos de una asignación (lo llama ops.sp_arribo_automatico o se corre a mano) */
/* Estado en CYBER de los stores de Banbaj (los de CYBER_PROC_*): cada uno debe existir, estar VALID y verse con el usuario
   del servidor vinculado (all_objects solo muestra lo que ese usuario puede ejecutar).
   @procs = lista de nombres (OWNER.NOMBRE) separada por comas; NULL = los tres.
   @detalle = "JSP_X: VALID · JSP_Y: no existe o sin EXECUTE"; @faltan = solo los que no sirven (NULL = todos bien).
   Prueba: si existe #cyber_objetos (OBJETO, ESTATUS) se usa en lugar de consultar CYBER (y #cyber_errores (TEXTO) para all_errors). */
CREATE OR ALTER PROCEDURE ops.sp_cyber_stores_estado
    @cliente VARCHAR(10),
    @procs   NVARCHAR(1000) = NULL,
    @faltan  NVARCHAR(2000) = NULL OUTPUT,
    @detalle NVARCHAR(2000) = NULL OUTPUT,
    @errores NVARCHAR(MAX)  = NULL OUTPUT     -- errores de compilación de los INVALID (all_errors)
AS
BEGIN
    SET NOCOUNT ON;
    SET @errores = NULL;
    DECLARE @srv SYSNAME = ISNULL(NULLIF(cfg.fn_param(@cliente, 'CYBER_LINKED_SERVER'), N''), N'CYBER'), @in NVARCHAR(MAX), @q NVARCHAR(MAX), @sql NVARCHAR(MAX);
    SET @procs = ISNULL(@procs, CONCAT(ISNULL(NULLIF(cfg.fn_param(@cliente, 'CYBER_PROC_CORREOS'), N''), N'RCVRY.JSP_CORREOS_486_BANBAJ'), N',',
                                       ISNULL(NULLIF(cfg.fn_param(@cliente, 'CYBER_PROC_TELEFONOS'), N''), N'RCVRY.JSP_TEL_REMESA_486_BANBAJ'), N',',
                                       ISNULL(NULLIF(cfg.fn_param(@cliente, 'CYBER_PROC_TEL_DEPURA'), N''), N'RCVRY.JSP_TELEFONOS_DEPURA_486')));
    CREATE TABLE #p (ORDEN INT IDENTITY(1,1), OWNER NVARCHAR(128), NOMBRE NVARCHAR(128));
    INSERT INTO #p (OWNER, NOMBRE)
    SELECT UPPER(IIF(CHARINDEX(N'.', v) > 0, LEFT(v, CHARINDEX(N'.', v) - 1), N'RCVRY')),
           UPPER(IIF(CHARINDEX(N'.', v) > 0, SUBSTRING(v, CHARINDEX(N'.', v) + 1, 128), v))
    FROM (SELECT LTRIM(RTRIM(value)) AS v FROM STRING_SPLIT(@procs, N',')) x WHERE v <> N'';
    IF EXISTS (SELECT 1 FROM #p WHERE OWNER + NOMBRE LIKE N'%[^A-Za-z0-9_$#]%' OR OWNER = N'' OR NOMBRE = N'')
        THROW 50779, 'Nombre de store de CYBER inválido (solo letras, números y _).', 1;
    CREATE TABLE #o (OBJETO NVARCHAR(300), ESTATUS NVARCHAR(30));
    IF OBJECT_ID('tempdb..#cyber_objetos') IS NOT NULL
        INSERT INTO #o SELECT UPPER(OBJETO), UPPER(ESTATUS) FROM #cyber_objetos;
    ELSE
    BEGIN
        SET @in = (SELECT STRING_AGG(CAST(N'(owner = ''' + OWNER + N''' and object_name = ''' + NOMBRE + N''')' AS NVARCHAR(MAX)), N' or ') FROM #p);
        SET @q = N'select owner || ''.'' || object_name, status from all_objects where object_type = ''PROCEDURE'' and (' + @in + N')';
        SET @sql = N'INSERT INTO #o (OBJETO, ESTATUS) EXEC (N''' + REPLACE(@q, N'''', N'''''') + N''') AT ' + QUOTENAME(@srv) + N';';
        EXEC (@sql);
    END;
    SELECT @detalle = STRING_AGG(CAST(CONCAT(p.NOMBRE, N': ', COALESCE(o.ESTATUS, N'no existe o el usuario de CYBER no tiene EXECUTE')) AS NVARCHAR(MAX)), N' · ') WITHIN GROUP (ORDER BY p.ORDEN),
           @faltan  = STRING_AGG(CASE WHEN ISNULL(o.ESTATUS, N'') <> N'VALID' THEN CAST(p.OWNER + N'.' + p.NOMBRE AS NVARCHAR(MAX)) END, N', ') WITHIN GROUP (ORDER BY p.ORDEN)
    FROM #p p LEFT JOIN #o o ON o.OBJETO = p.OWNER + N'.' + p.NOMBRE;
    /* Los que están INVALID no compilan: se traen sus errores de compilación (all_errors) para el DBA */
    IF EXISTS (SELECT 1 FROM #p p JOIN #o o ON o.OBJETO = p.OWNER + N'.' + p.NOMBRE WHERE o.ESTATUS = N'INVALID')
    BEGIN
        CREATE TABLE #err (TEXTO NVARCHAR(1000));
        IF OBJECT_ID('tempdb..#cyber_errores') IS NOT NULL
            INSERT INTO #err SELECT TEXTO FROM #cyber_errores;
        ELSE
        BEGIN
            BEGIN TRY
                SET @in = (SELECT STRING_AGG(CAST(N'(owner = ''' + p.OWNER + N''' and name = ''' + p.NOMBRE + N''')' AS NVARCHAR(MAX)), N' or ')
                           FROM #p p JOIN #o o ON o.OBJETO = p.OWNER + N'.' + p.NOMBRE WHERE o.ESTATUS = N'INVALID');
                SET @q = N'select * from (select name || '' linea '' || line || '', col '' || position || '': '' || substr(replace(text, chr(10), '' ''), 1, 300) '
                       + N'from all_errors where attribute = ''ERROR'' and (' + @in + N') order by name, sequence) where rownum <= 12';
                SET @sql = N'INSERT INTO #err (TEXTO) EXEC (N''' + REPLACE(@q, N'''', N'''''') + N''') AT ' + QUOTENAME(@srv) + N';';
                EXEC (@sql);
            END TRY
            BEGIN CATCH
                INSERT INTO #err VALUES (CONCAT(N'(no se pudieron leer los errores de compilación: ', ERROR_MESSAGE(), N')'));
            END CATCH;
        END;
        SET @errores = (SELECT STRING_AGG(CAST(TEXTO AS NVARCHAR(MAX)), N' | ') FROM #err);
        IF @errores IS NULL SET @errores = N'(all_errors no trae renglones para el usuario de CYBER; el DBA lo ve con: SHOW ERRORS PROCEDURE RCVRY.<store>)';
    END;
END;
GO

CREATE OR ALTER PROCEDURE ops.sp_arribar_cyber
    @id_corrida   INT,
    @que          VARCHAR(10),            -- CORREOS / TELEFONOS
    @solo_mostrar BIT = 0                 -- 1 = regresa los bloques PL/SQL sin tocar CYBER
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @proceso VARCHAR(10), @n INT, @r INT, @msg NVARCHAR(4000), @paso VARCHAR(40) = 'ARRIBO ' + UPPER(@que), @bandera BIT = 0;
    DECLARE @cli VARCHAR(10), @modo NVARCHAR(20) = N'ACTUAL', @nuevos INT;
    SELECT @proceso = PROCESO FROM ops.CORRIDA WHERE ID_CORRIDA = @id_corrida;
    SET @que = UPPER(LTRIM(RTRIM(@que)));
    IF @proceso IS NULL OR @proceso <> 'ASIG' THROW 50763, 'Indica una corrida de asignación.', 1;
    IF @que NOT IN ('CORREOS', 'TELEFONOS') THROW 50764, '@que debe ser CORREOS o TELEFONOS.', 1;
    IF @@TRANCOUNT > 0 AND @solo_mostrar = 0 THROW 50765, 'El arribo a CYBER no puede correr dentro de una transacción.', 1;

    BEGIN TRY
        IF ops.fn_corrida_sin_cyber(@id_corrida) = 1 AND @solo_mostrar = 0
        BEGIN
            SET @msg = CONCAT(N'La corrida ', @id_corrida, N' se corrió sin CYBER (@sin_cyber = 1): no se arriba. Para arribarla: UPDATE ops.CORRIDA SET SIN_CYBER = 0 WHERE ID_CORRIDA = ',
                              @id_corrida, N'; y vuelve a correr EXEC ops.sp_arribar_cyber ', @id_corrida, N', ''', @que, N''';');
            THROW 50781, @msg, 1;
        END;
        /* Antes de tocar CYBER: el store que se va a ejecutar debe existir y estar VALID. Si falta, no se vacía ninguna tabla de trabajo. */
        SET @cli = (SELECT CLIENTE FROM ops.CORRIDA WHERE ID_CORRIDA = @id_corrida);
        IF @solo_mostrar = 0 AND ISNULL(cfg.fn_param(@cli, 'CYBER_SOLO_LECTURA'), '0') <> '1'
           AND (OBJECT_ID('tempdb..#cyber_objetos') IS NOT NULL
                OR EXISTS (SELECT 1 FROM sys.servers WHERE name = ISNULL(NULLIF(cfg.fn_param(@cli, 'CYBER_LINKED_SERVER'), N''), N'CYBER')))
        BEGIN
            DECLARE @st NVARCHAR(400), @st_faltan NVARCHAR(2000), @st_det NVARCHAR(2000), @st_err NVARCHAR(MAX), @md NVARCHAR(20);
            SET @md = UPPER(ISNULL(NULLIF(LTRIM(RTRIM(cfg.fn_param(@cli, 'TEL_DEPURACION'))), N''), N'ACTUAL'));
            SET @st = CASE WHEN @que = 'CORREOS' THEN ISNULL(NULLIF(cfg.fn_param(@cli, 'CYBER_PROC_CORREOS'), N''), N'RCVRY.JSP_CORREOS_486_BANBAJ')
                           WHEN @md = N'ACTUAL' THEN ISNULL(NULLIF(cfg.fn_param(@cli, 'CYBER_PROC_TELEFONOS'), N''), N'RCVRY.JSP_TEL_REMESA_486_BANBAJ')
                           ELSE ISNULL(NULLIF(cfg.fn_param(@cli, 'CYBER_PROC_TEL_DEPURA'), N''), N'RCVRY.JSP_TELEFONOS_DEPURA_486') END;
            EXEC ops.sp_cyber_stores_estado @cli, @st, @st_faltan OUTPUT, @st_det OUTPUT, @st_err OUTPUT;
            IF @st_faltan IS NOT NULL
            BEGIN
                SET @msg = CONCAT(N'No se tocó CYBER: el store ', @st_faltan, N' no está listo (', @st_det, N'). ',
                                  IIF(@st_err IS NULL, N'', CONCAT(N'Errores de compilación: ', LEFT(@st_err, 1500), N'. ')),
                                  N'El DBA lo instala desde cyber/486/oracle/ (store nuevo; los de producción no se tocan) y da EXECUTE al usuario del servidor vinculado. ',
                                  N'Después: EXEC ops.sp_arribar_cyber ', @id_corrida, N', ''', @que, N''';');
                THROW 50780, @msg, 1;
            END;
        END;
        IF @que = 'CORREOS'
        BEGIN
            /* Sin remesa, JSP_CORREOS_486_BANBAJ inactivaría todos los correos del 486 */
            IF NOT EXISTS (SELECT 1 FROM ops.CORREO WHERE ID_CORRIDA = @id_corrida)
                THROW 50766, 'La corrida no tiene correos para la remesa; no se ejecuta JSP_CORREOS_486_BANBAJ.', 1;
            IF @solo_mostrar = 0 EXEC ops.sp_bajar_cyber 'CORREOS', @id_corrida = @id_corrida;   -- arma MAIL_INSERTA_NUEVOS
            EXEC ops.sp_cyber_remesa @id_corrida, 'MAIL', @n OUTPUT;
            EXEC ops.sp_cyber_ejecutar @id_corrida, 'MAIL_INSERTA_NUEVOS', @solo_mostrar;
            EXEC ops.sp_cyber_ejecutar @id_corrida, 'MAIL_ACTIVA_BANDERA', @solo_mostrar;
            SET @bandera = 1;
            EXEC ops.sp_cyber_ejecutar @id_corrida, 'MAIL_BORRA', @solo_mostrar;
            EXEC ops.sp_cyber_ejecutar @id_corrida, 'MAIL_REMESA', @solo_mostrar;
            EXEC ops.sp_cyber_ejecutar @id_corrida, 'MAIL_ACTUALIZA', @solo_mostrar;
            EXEC ops.sp_cyber_ejecutar @id_corrida, 'MAIL_INACTIVA_BANDERA', @solo_mostrar;
            SET @bandera = 0;
            SET @msg = CONCAT(N'Correos arribados a CYBER: remesa de ', @n, N' · nuevos insertados: ',
                              (SELECT COUNT(*) FROM ops.CYBER_SCRIPT WHERE ID_CORRIDA = @id_corrida AND SCRIPT = 'MAIL_INSERTA_NUEVOS' AND SENTENCIA LIKE N'INSERT%'));
        END
        ELSE
        BEGIN
            /* Sin teléfonos nuestros, cualquiera de los dos stores inactivaría todos los teléfonos del 486 */
            IF NOT EXISTS (SELECT 1 FROM ops.TELEFONO WHERE ID_CORRIDA = @id_corrida)
                THROW 50767, 'La corrida no tiene teléfonos; no se ejecuta la depuración de teléfonos en CYBER.', 1;
            /* Modo (TEL_DEPURACION): ACTUAL = remesa completa y JSP_TEL_REMESA_486_BANBAJ; DIFERENCIA = foto de PHONE,
               comparación aquí y a CYBER solo lo que cambia (JSP_TELEFONOS_DEPURA_486). NUEVOS se toma como DIFERENCIA. */
            SET @cli = (SELECT CLIENTE FROM ops.CORRIDA WHERE ID_CORRIDA = @id_corrida);
            SET @modo = UPPER(ISNULL(NULLIF(LTRIM(RTRIM(cfg.fn_param(@cli, 'TEL_DEPURACION'))), N''), N'ACTUAL'));
            IF @modo = N'NUEVOS' SET @modo = N'DIFERENCIA';
            IF @modo NOT IN (N'ACTUAL', N'DIFERENCIA') THROW 50758, 'TEL_DEPURACION debe ser ACTUAL o DIFERENCIA.', 1;
            /* Bandera de CYBER encendida durante toda la depuración (si la corrida no trae su script, se arma aquí) */
            IF NOT EXISTS (SELECT 1 FROM ops.CYBER_SCRIPT WHERE ID_CORRIDA = @id_corrida AND SCRIPT = 'TEL_ACTIVA_BANDERA')
                EXEC ops.sp_tel_bandera_script @id_corrida;
            EXEC ops.sp_cyber_ejecutar @id_corrida, 'TEL_ACTIVA_BANDERA', @solo_mostrar;
            SET @bandera = 1;
            IF @modo = N'ACTUAL'
            BEGIN
                UPDATE ops.CYBER_SCRIPT SET SENTENCIA = N'TRUNCATE TABLE RCVRY.JSP_TAB_TEL_REMESA_486;'
                WHERE ID_CORRIDA = @id_corrida AND SCRIPT = 'TEL_BORRA' AND NUM = 1;
                UPDATE ops.CYBER_SCRIPT SET SENTENCIA = CONCAT(N'EXECUTE ', ISNULL(NULLIF(cfg.fn_param(@cli, 'CYBER_PROC_TELEFONOS'), N''), N'RCVRY.JSP_TEL_REMESA_486_BANBAJ'), N';')
                WHERE ID_CORRIDA = @id_corrida AND SCRIPT = 'TEL_ACTUALIZA' AND NUM = 1;
                EXEC ops.sp_cyber_remesa @id_corrida, 'TEL', @n OUTPUT;
                EXEC ops.sp_cyber_ejecutar @id_corrida, 'TEL_BORRA', @solo_mostrar;
                EXEC ops.sp_cyber_ejecutar @id_corrida, 'TEL_REMESA', @solo_mostrar;
                /* La remesa en CYBER debe cuadrar con nuestro archivo antes de que el store inactive lo que no está en ella */
                IF @solo_mostrar = 0 EXEC ops.sp_tel_remesa_validar @id_corrida;
                EXEC ops.sp_cyber_ejecutar @id_corrida, 'TEL_ACTUALIZA', @solo_mostrar;
                SET @msg = CONCAT(N'Depuración de teléfonos en CYBER (ACTUAL): remesa de ', @n, N' (cuadra con RCVRY.JSP_TAB_TEL_REMESA_486)');
            END
            ELSE
            BEGIN
                /* Foto de PHONE y diferencia (con @solo_mostrar se muestra lo último que se calculó) */
                IF @solo_mostrar = 0
                    EXEC ops.sp_tel_depura_calcular @id_corrida, @cambios = @n OUTPUT, @nuevos = @nuevos OUTPUT;
                ELSE
                BEGIN
                    SELECT @n = COUNT(*), @nuevos = ISNULL(SUM(CASE WHEN ACCION = 'N' THEN 1 ELSE 0 END), 0) FROM ops.TEL_DEPURA WHERE ID_CORRIDA = @id_corrida;
                    IF NOT EXISTS (SELECT 1 FROM ops.CYBER_SCRIPT WHERE ID_CORRIDA = @id_corrida AND SCRIPT = 'TEL_DEPURA')
                        UPDATE ops.CYBER_SCRIPT
                        SET SENTENCIA = CASE SCRIPT WHEN 'TEL_BORRA' THEN N'TRUNCATE TABLE RCVRY.JSP_TAB_TEL_DEPURA_486;'
                                        ELSE CONCAT(N'EXECUTE ', ISNULL(NULLIF(cfg.fn_param(@cli, 'CYBER_PROC_TEL_DEPURA'), N''), N'RCVRY.JSP_TELEFONOS_DEPURA_486'),
                                                    N'(', ISNULL(NULLIF(cfg.fn_param(@cli, 'CYBER_BANDERA_TELEFONOS'), N''), N'416'), N', 0, 0);') END
                        WHERE ID_CORRIDA = @id_corrida AND SCRIPT IN ('TEL_BORRA', 'TEL_ACTUALIZA') AND NUM = 1;
                END;
                /* Sin cambios no hay nada que subir ni que ejecutar */
                IF @n > 0 OR @solo_mostrar = 1
                BEGIN
                    EXEC ops.sp_cyber_ejecutar @id_corrida, 'TEL_BORRA', @solo_mostrar;
                    EXEC ops.sp_cyber_ejecutar @id_corrida, 'TEL_DEPURA', @solo_mostrar;
                    IF @solo_mostrar = 0 EXEC ops.sp_tel_remesa_validar @id_corrida, @depura = 1;
                    EXEC ops.sp_cyber_ejecutar @id_corrida, 'TEL_ACTUALIZA', @solo_mostrar;
                END;
                SET @msg = CONCAT(N'Depuración de teléfonos en CYBER (DIFERENCIA): ', @n, N' cambios',
                                  CASE WHEN @n > 0 THEN N' (cuadran con RCVRY.JSP_TAB_TEL_DEPURA_486)' ELSE N', no se ejecutó el store' END,
                                  N' · nuevos para el SCBTEL: ', ISNULL(@nuevos, 0));
            END;
            EXEC ops.sp_cyber_ejecutar @id_corrida, 'TEL_INACTIVA_BANDERA', @solo_mostrar;
            SET @bandera = 0;
        END;
        IF @solo_mostrar = 0 EXEC ops.sp_log @id_corrida, @paso, 'OK', @n, @msg;
        /* Con la depuración de teléfonos OK, asignaciones ya puede subir el SCBTEL: se escribe y se avisa */
        IF @que = 'TELEFONOS' AND @solo_mostrar = 0
        BEGIN
            DECLARE @tel NVARCHAR(400) = ISNULL(cfg.fn_param((SELECT CLIENTE FROM ops.CORRIDA WHERE ID_CORRIDA = @id_corrida), 'ARCHIVOS_DESPUES_DEPURACION_TEL'), N'SCBTEL');
            /* Sin teléfonos nuevos no hay SCBTEL que escribir ni que subir */
            IF @modo = N'DIFERENCIA' AND ISNULL(@nuevos, 0) = 0
                SET @tel = NULLIF((SELECT STRING_AGG(CAST(LTRIM(RTRIM(value)) AS NVARCHAR(MAX)), N',') FROM STRING_SPLIT(@tel, N',') WHERE UPPER(LTRIM(RTRIM(value))) <> N'SCBTEL'), N'');
            IF @tel IS NOT NULL
                EXEC ops.sp_exportar_auto @id_corrida, @solo = @tel;
        END;
    END TRY
    BEGIN CATCH
        SET @msg = ERROR_MESSAGE();
        /* La bandera no se queda encendida si algo falla */
        IF @bandera = 1 AND @solo_mostrar = 0
        BEGIN
            DECLARE @apaga VARCHAR(40) = CASE WHEN @que = 'CORREOS' THEN 'MAIL_INACTIVA_BANDERA' ELSE 'TEL_INACTIVA_BANDERA' END;
            BEGIN TRY EXEC ops.sp_cyber_ejecutar @id_corrida, @apaga; END TRY BEGIN CATCH END CATCH;
        END;
        IF @solo_mostrar = 0 EXEC ops.sp_log @id_corrida, @paso, 'ERROR', NULL, @msg;
        THROW;
    END CATCH;
END;
GO

/* Baja de CYBER lo necesario para detectar el arribo: cuentas activas del 486 con su domicilio
   (DELQMST) y teléfonos que dejó el arribo del SCBTEL (PHONE_G1). Va directo a tablas de paso. */
CREATE OR ALTER PROCEDURE ops.sp_arribo_bajar
    @cliente   VARCHAR(10) = '486',
    @telefonos BIT = 1
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @srv SYSNAME = ISNULL(cfg.fn_param(@cliente, 'CYBER_LINKED_SERVER'), 'CYBER'),
            @dom NVARCHAR(128) = NULLIF(LTRIM(RTRIM(cfg.fn_param(@cliente, 'CYBER_COLUMNA_DOMICILIO'))), N''),
            @hostup NVARCHAR(200) = NULLIF(LTRIM(RTRIM(cfg.fn_param(@cliente, 'CYBER_HOSTUP_EXPR'))), N''),
            @q NVARCHAR(MAX), @sql NVARCHAR(MAX), @msg NVARCHAR(400);
    IF NOT EXISTS (SELECT 1 FROM sys.servers WHERE name = @srv)
    BEGIN
        SET @msg = CONCAT(N'No existe el servidor vinculado ', @srv, N'. Captura la credencial CYBER_ORACLE y corre EXEC cfg.sp_cyber_conectar;');
        THROW 50823, @msg, 1;
    END;
    IF @dom LIKE N'%[^A-Za-z0-9_]%' THROW 50768, 'CYBER_COLUMNA_DOMICILIO inválida (solo el nombre de la columna de DELQMST).', 1;
    IF @hostup LIKE N'%;%' OR @hostup LIKE N'%--%' OR @hostup LIKE N'%/*%'
        THROW 50775, 'CYBER_HOSTUP_EXPR inválida: solo una expresión sobre DMHOSTUP, sin ; ni comentarios.', 1;

    /* Cuentas activas del 486 con su domicilio y su DMHOSTUP (validación de saldos del equipo, val.txt) */
    TRUNCATE TABLE stg.CYBER_HOSTUP;
    TRUNCATE TABLE stg.CYBER_DELQMST_ACT;
    SET @q = N'select DMACCT, ' + ISNULL(@dom, N'cast(null as varchar2(80))') + N', ' + ISNULL(@hostup, N'cast(null as varchar2(30))')
           + N' from RCVRY.delqmst where DMACCTG = ''1'' and DMCOMPANY = ''' + @cliente + N''' and DMSTATUS is null';
    SET @sql = N'INSERT INTO stg.CYBER_DELQMST_ACT (CUENTA, DOMICILIO, HOSTUP) EXEC (N''' + REPLACE(@q, N'''', N'''''') + N''') AT ' + QUOTENAME(@srv) + N';';
    EXEC (@sql);
    /* Resumen por fecha, como el val.txt del equipo (consulta y diagnóstico) */
    IF @hostup IS NOT NULL
        INSERT INTO stg.CYBER_HOSTUP (FECHA, CUENTAS)
        SELECT HOSTUP, COUNT(*) FROM stg.CYBER_DELQMST_ACT GROUP BY HOSTUP;
    IF @telefonos = 1
    BEGIN
        TRUNCATE TABLE stg.CYBER_PHONE_G1;
        SET @q = N'select PHACCT, PHAREACODE, PHPHONE from RCVRY.phone_g1 where PHACCTG = ''1'' and PHACCT like ''' + @cliente + N'-%''';
        SET @sql = N'INSERT INTO stg.CYBER_PHONE_G1 (CUENTA, AREA, TELEFONO) EXEC (N''' + REPLACE(@q, N'''', N'''''') + N''') AT ' + QUOTENAME(@srv) + N';';
        EXEC (@sql);
    END;
END;
GO

/* Cuentas del SCBSDOS de una corrida (campo CUENTA, en la posición de cfg.SALIDA): lo que se compara contra DELQMST */
CREATE OR ALTER FUNCTION ops.fn_arribo_cuentas_sdos (@id_corrida INT)
RETURNS TABLE
AS
RETURN
    SELECT DISTINCT CAST(LTRIM(RTRIM(SUBSTRING(l.LINEA, p.INI + 1, p.ANCHO))) AS NVARCHAR(60)) AS CUENTA
    FROM ops.CORRIDA c
    CROSS APPLY (SELECT s.ANCHO,
                        (SELECT ISNULL(SUM(x.ANCHO), 0) FROM cfg.SALIDA x
                         WHERE x.CLIENTE = s.CLIENTE AND x.ARCHIVO = 'SCBSDOS' AND x.ACTIVO = 1 AND x.ORDEN < s.ORDEN) AS INI
                 FROM cfg.SALIDA s
                 WHERE s.CLIENTE = c.CLIENTE AND s.ARCHIVO = 'SCBSDOS' AND s.ACTIVO = 1 AND s.CAMPO = 'CUENTA') p
    JOIN ops.SALIDA_LINEA l ON l.ID_CORRIDA = c.ID_CORRIDA AND l.ARCHIVO = 'SCBSDOS'
    WHERE c.ID_CORRIDA = @id_corrida
      AND LTRIM(RTRIM(SUBSTRING(l.LINEA, p.INI + 1, p.ANCHO))) <> N'';
GO

/* DMHOSTUP como fecha: el texto que deja CYBER_HOSTUP_EXPR (AAAAMMDD de fábrica, AAAA-MM-DD, DD/MM/AAAA o DD/MM/AA) */
CREATE OR ALTER FUNCTION ops.fn_fecha_hostup (@txt NVARCHAR(30))
RETURNS TABLE
AS
RETURN
    SELECT CASE WHEN t.V LIKE N'[12][0-9][0-9][0-9][01][0-9][0-3][0-9]%' THEN TRY_CONVERT(DATE, LEFT(t.V, 8), 112)
                WHEN t.V LIKE N'[12][0-9][0-9][0-9]-[01][0-9]-[0-3][0-9]%' THEN TRY_CONVERT(DATE, LEFT(t.V, 10), 23)
                WHEN t.V LIKE N'[0-3][0-9]/[01][0-9]/[12][0-9][0-9][0-9]%' THEN TRY_CONVERT(DATE, LEFT(t.V, 10), 103)
                WHEN t.V LIKE N'[0-3][0-9]/[01][0-9]/[0-9][0-9]%' THEN TRY_CONVERT(DATE, LEFT(t.V, 8), 3)
           END AS FECHA
    FROM (SELECT LTRIM(ISNULL(@txt, N'')) AS V) t;
GO

/* Foto de lo que le falta a CYBER al terminar la asignación, antes de que existan los archivos
   (los TXT solo se escriben con ops.sp_exportar_salidas, así que el operador no pudo haber subido nada):
     CUENTA     cuentas del SCBSDOS que no están activas en DELQMST (nuevas y reasignadas)
     DOMICILIO  cuentas activas cuyo domicilio en CYBER es distinto al que manda el SCBSDOS (CYBER_COLUMNA_DOMICILIO)
     TELEFONO   teléfonos del SCBTEL (de todas las cuentas) que no están en PHONE_G1
   ops.sp_arribo_automatico da por subido cada archivo cuando ya llegó lo pendiente. */
CREATE OR ALTER PROCEDURE ops.sp_arribo_base
    @id_corrida INT,
    @sin_bajar  BIT = 0              -- 1 = usa lo que ya está en las tablas de paso
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @cliente VARCHAR(10), @proceso VARCHAR(10), @o_cta INT, @w_cta INT, @o_dom INT, @w_dom INT,
            @usa_dom BIT, @c INT, @d INT, @t INT, @msg NVARCHAR(400);
    SELECT @cliente = CLIENTE, @proceso = PROCESO FROM ops.CORRIDA WHERE ID_CORRIDA = @id_corrida;
    IF @proceso IS NULL OR @proceso <> 'ASIG' THROW 50763, 'Indica una corrida de asignación.', 1;
    IF @sin_bajar = 0 EXEC ops.sp_arribo_bajar @cliente, 1;
    SET @usa_dom = CASE WHEN NULLIF(LTRIM(RTRIM(cfg.fn_param(@cliente, 'CYBER_COLUMNA_DOMICILIO'))), N'') IS NULL THEN 0 ELSE 1 END;

    /* Posición de CUENTA y DMADDR1 en el SCBSDOS: se compara exactamente lo que se manda */
    SELECT @o_cta = (SELECT ISNULL(SUM(x.ANCHO), 0) FROM cfg.SALIDA x WHERE x.CLIENTE = @cliente AND x.ARCHIVO = 'SCBSDOS' AND x.ACTIVO = 1 AND x.ORDEN < s.ORDEN),
           @w_cta = s.ANCHO
    FROM cfg.SALIDA s WHERE s.CLIENTE = @cliente AND s.ARCHIVO = 'SCBSDOS' AND s.ACTIVO = 1 AND s.CAMPO = 'CUENTA';
    SELECT @o_dom = (SELECT ISNULL(SUM(x.ANCHO), 0) FROM cfg.SALIDA x WHERE x.CLIENTE = @cliente AND x.ARCHIVO = 'SCBSDOS' AND x.ACTIVO = 1 AND x.ORDEN < s.ORDEN),
           @w_dom = s.ANCHO
    FROM cfg.SALIDA s WHERE s.CLIENTE = @cliente AND s.ARCHIVO = 'SCBSDOS' AND s.ACTIVO = 1 AND s.CAMPO = 'DMADDR1';
    IF @w_cta IS NULL THROW 50769, 'El SCBSDOS no tiene el campo CUENTA en cfg.SALIDA.', 1;
    IF @w_dom IS NULL SET @usa_dom = 0;

    SELECT CUENTA, MAX(DOM) AS DOM INTO #l
    FROM (SELECT LTRIM(RTRIM(SUBSTRING(LINEA, @o_cta + 1, @w_cta))) AS CUENTA,
                 CASE WHEN @usa_dom = 1 THEN UPPER(LTRIM(RTRIM(SUBSTRING(LINEA, @o_dom + 1, @w_dom)))) END AS DOM
          FROM ops.SALIDA_LINEA WHERE ID_CORRIDA = @id_corrida AND ARCHIVO = 'SCBSDOS') z
    WHERE CUENTA <> N'' GROUP BY CUENTA;
    SELECT LTRIM(RTRIM(CUENTA)) AS CUENTA, MAX(UPPER(LTRIM(RTRIM(ISNULL(DOMICILIO, N''))))) AS DOM INTO #d
    FROM stg.CYBER_DELQMST_ACT WHERE CUENTA IS NOT NULL GROUP BY LTRIM(RTRIM(CUENTA));
    CREATE UNIQUE CLUSTERED INDEX IX ON #d (CUENTA);
    SELECT DISTINCT LTRIM(RTRIM(CUENTA)) AS CUENTA, LTRIM(RTRIM(AREA)) AS AREA, LTRIM(RTRIM(TELEFONO)) AS TELEFONO INTO #g
    FROM stg.CYBER_PHONE_G1 WHERE CUENTA IS NOT NULL;
    CREATE CLUSTERED INDEX IX ON #g (CUENTA, AREA, TELEFONO);

    DELETE FROM ops.ARRIBO_PENDIENTE WHERE ID_CORRIDA = @id_corrida;
    INSERT INTO ops.ARRIBO_PENDIENTE (ID_CORRIDA, TIPO, CUENTA, VALOR)
    SELECT @id_corrida, CASE WHEN d.CUENTA IS NULL THEN 'CUENTA' ELSE 'DOMICILIO' END, l.CUENTA, l.DOM
    FROM #l l LEFT JOIN #d d ON d.CUENTA = l.CUENTA
    WHERE d.CUENTA IS NULL OR (@usa_dom = 1 AND ISNULL(l.DOM, N'') <> d.DOM);
    INSERT INTO ops.ARRIBO_PENDIENTE (ID_CORRIDA, TIPO, CUENTA, AREA, TELEFONO)
    SELECT DISTINCT @id_corrida, 'TELEFONO', t.CUENTA2, t.AREA, t.TELEFONO
    FROM ops.TELEFONO t
    WHERE t.ID_CORRIDA = @id_corrida
      AND NOT EXISTS (SELECT 1 FROM #g g WHERE g.CUENTA = t.CUENTA2 AND g.AREA = t.AREA AND g.TELEFONO = t.TELEFONO);

    SELECT @c = SUM(CASE WHEN TIPO = 'CUENTA' THEN 1 ELSE 0 END), @d = SUM(CASE WHEN TIPO = 'DOMICILIO' THEN 1 ELSE 0 END),
           @t = SUM(CASE WHEN TIPO = 'TELEFONO' THEN 1 ELSE 0 END)
    FROM ops.ARRIBO_PENDIENTE WHERE ID_CORRIDA = @id_corrida;
    SET @msg = CONCAT(N'Pendiente en CYBER: ', ISNULL(@c, 0), N' cuentas, ', ISNULL(@d, 0), N' domicilios, ', ISNULL(@t, 0), N' teléfonos');
    EXEC ops.sp_log @id_corrida, 'ARRIBO BASE', 'OK', NULL, @msg;
END;
GO

/* Detecta si el operador ya subió el SCBSDOS y el SCBTEL de la asignación del día y arriba lo que falte.
   Se compara contra lo que estaba pendiente (ops.ARRIBO_PENDIENTE, foto de ops.sp_arribo_base), no contra
   las altas, para que funcione aunque no haya cuentas nuevas:
     SCBSDOS subido = validación de saldos del equipo, por cuenta: al menos ARRIBO_SDOS_MIN_PCT % (100 = todas) de las
                      cuentas del SCBSDOS de esta corrida están activas en DELQMST con DMHOSTUP del día (CYBER_HOSTUP_EXPR).
                      Una asignación con cuentas que ya venían en otra anterior del mismo día espera a que esa tenga sus
                      saldos arriba y luego valida solo las suyas. Con CYBER_HOSTUP_EXPR vacío: al menos ARRIBO_MIN_PCT % de las cuentas y domicilios
                      pendientes ya están en DELQMST.
     SCBTEL subido  = al menos ARRIBO_MIN_PCT % de los teléfonos pendientes ya están en PHONE_G1, y las cuentas
                      pendientes ya están activas (JSP_TEL_REMESA_486_BANBAJ solo trabaja cuentas activas).
     Sin pendientes = CYBER ya tiene todo lo que necesita el procedimiento: se arriba en la siguiente vuelta.
   EXEC ops.sp_marcar_arribo <corrida>, 'FIN' da todo por subido. */
CREATE OR ALTER PROCEDURE ops.sp_arribo_automatico
    @fecha      DATE = NULL,
    @cliente    VARCHAR(10) = '486',
    @sin_bajar  BIT = 0,                 -- 1 = usa lo que ya está en stg.CYBER_DELQMST_ACT y stg.CYBER_PHONE_G1 (pruebas)
    @resultado  NVARCHAR(400) = NULL OUTPUT,
    @id_corrida INT = NULL               -- NULL = cada asignación OK del día, de la más antigua a la más reciente
AS
BEGIN
    SET NOCOUNT ON;
    SET @fecha = ISNULL(@fecha, CAST(GETDATE() AS DATE));
    IF ISNULL(cfg.fn_param(@cliente, 'ARRIBO_AUTOMATICO'), '0') <> '1'
    BEGIN
        SET @resultado = N'ARRIBO AUTOMATICO APAGADO';
        SELECT @resultado AS ARRIBO;
        RETURN;
    END;
    /* Una asignación por segmento: el arribo de cada una sigue su propio camino. Se revisan todas las del día;
       si solo hay una, el resultado es el de siempre. */
    IF @id_corrida IS NULL
    BEGIN
        DECLARE @c INT, @r1 NVARCHAR(400), @todas NVARCHAR(4000) = N'', @k INT = 0;
        DECLARE ca CURSOR LOCAL FAST_FORWARD FOR
            SELECT ID_CORRIDA FROM ops.CORRIDA
            WHERE CLIENTE = @cliente AND PROCESO = 'ASIG' AND ESTATUS = 'OK'
              AND (FECHA_PROCESO = @fecha OR CAST(INICIO AS DATE) = @fecha)      -- también las bases atrasadas que corrieron hoy
            ORDER BY ID_CORRIDA;
        OPEN ca; FETCH NEXT FROM ca INTO @c;
        WHILE @@FETCH_STATUS = 0
        BEGIN
            SET @r1 = NULL;
            EXEC ops.sp_arribo_automatico @fecha = @fecha, @cliente = @cliente, @sin_bajar = @sin_bajar, @resultado = @r1 OUTPUT, @id_corrida = @c;
            SET @k += 1;
            SET @todas = CONCAT(@todas, CASE WHEN @k > 1 THEN N' | ' ELSE N'' END, N'corrida ', @c, N': ', @r1);
            SET @resultado = @r1;
            FETCH NEXT FROM ca INTO @c;
        END;
        CLOSE ca; DEALLOCATE ca;
        IF @k = 0
        BEGIN
            SET @resultado = N'SIN ASIGNACION OK DEL DIA';
            SELECT @resultado AS ARRIBO;
        END
        ELSE IF @k > 1
            SET @resultado = LEFT(@todas, 400);
        RETURN;
    END;
    DECLARE @id INT, @srv SYSNAME = ISNULL(cfg.fn_param(@cliente, 'CYBER_LINKED_SERVER'), 'CYBER'),
            @min DECIMAL(5,2) = ISNULL(TRY_CONVERT(DECIMAL(5,2), cfg.fn_param(@cliente, 'ARRIBO_MIN_PCT')), 95),
            @p_c INT, @r_c INT, @p_d INT, @r_d INT, @p_t INT, @r_t INT, @ok_c BIT, @ok_d BIT, @ok_t BIT,
            @hecho_s BIT, @hecho_c BIT, @hecho_t BIT, @hecho_g BIT, @hecho_b BIT, @fin BIT, @listo_s BIT = 0, @res NVARCHAR(400) = N'',
            @err NVARCHAR(4000), @acc NVARCHAR(4000);

    SELECT @id = ID_CORRIDA FROM ops.CORRIDA
    WHERE ID_CORRIDA = @id_corrida AND CLIENTE = @cliente AND PROCESO = 'ASIG' AND ESTATUS = 'OK';
    IF @id IS NULL
    BEGIN
        SET @resultado = N'SIN ASIGNACION OK DEL DIA';
        SELECT @resultado AS ARRIBO;
        RETURN;
    END;
    IF ops.fn_corrida_sin_cyber(@id) = 1
    BEGIN
        SET @resultado = N'SIN CYBER (corrida con @sin_cyber = 1: no se arriba)';
        SELECT @resultado AS ARRIBO;
        RETURN;
    END;
    /* Pasos ya intentados (OK o ERROR: no se reintentan solos) */
    SET @hecho_s = CASE WHEN EXISTS (SELECT 1 FROM ops.BITACORA WHERE ID_CORRIDA = @id AND PASO = 'ARRIBO SALDOS' AND ESTATUS = 'OK') THEN 1 ELSE 0 END;
    SET @hecho_c = CASE WHEN EXISTS (SELECT 1 FROM ops.BITACORA WHERE ID_CORRIDA = @id AND PASO = 'ARRIBO CORREOS' AND ESTATUS IN ('OK', 'ERROR')) THEN 1 ELSE 0 END;
    SET @hecho_t = CASE WHEN EXISTS (SELECT 1 FROM ops.BITACORA WHERE ID_CORRIDA = @id AND PASO = 'ARRIBO TELEFONOS' AND ESTATUS IN ('OK', 'ERROR')) THEN 1 ELSE 0 END;
    SET @hecho_g = CASE WHEN EXISTS (SELECT 1 FROM ops.BITACORA WHERE ID_CORRIDA = @id AND PASO = 'GESCAR SIN TELEFONO' AND ESTATUS IN ('OK', 'ERROR')) THEN 1 ELSE 0 END;
    SET @hecho_b = CASE WHEN EXISTS (SELECT 1 FROM ops.BITACORA WHERE ID_CORRIDA = @id AND PASO = 'ARRIBO SCBTEL' AND ESTATUS = 'OK') THEN 1 ELSE 0 END;
    IF @hecho_s = 1 AND @hecho_c = 1 AND @hecho_t = 1 AND @hecho_g = 1 AND @hecho_b = 1
    BEGIN
        EXEC ops.sp_arribo_posterior @id;          -- blanqueo y confirmación, si quedaron pendientes (p. ej. tras un arribo a mano)
        SET @resultado = N'ARRIBO AUTOMATICO TERMINADO';
        SELECT @resultado AS ARRIBO, @id AS CORRIDA;
        RETURN;
    END;

    /* Lo que hay en CYBER ahora */
    IF @sin_bajar = 0
    BEGIN
        IF NOT EXISTS (SELECT 1 FROM sys.servers WHERE name = @srv)
        BEGIN
            SET @resultado = N'SIN SERVIDOR VINCULADO A CYBER';
            SELECT @resultado AS ARRIBO, @id AS CORRIDA;
            RETURN;
        END;
        EXEC ops.sp_arribo_bajar @cliente, 1;
    END;

    /* Sin foto (la asignación se corrió antes de esta versión o no alcanzó CYBER al terminar): se toma ahora
       y se compara en la siguiente vuelta */
    IF NOT EXISTS (SELECT 1 FROM ops.BITACORA WHERE ID_CORRIDA = @id AND PASO = 'ARRIBO BASE' AND ESTATUS = 'OK')
        EXEC ops.sp_arribo_base @id, @sin_bajar = 1;

    SELECT LTRIM(RTRIM(CUENTA)) AS CUENTA, MAX(UPPER(LTRIM(RTRIM(ISNULL(DOMICILIO, N''))))) AS DOM INTO #d
    FROM stg.CYBER_DELQMST_ACT WHERE CUENTA IS NOT NULL GROUP BY LTRIM(RTRIM(CUENTA));
    CREATE UNIQUE CLUSTERED INDEX IX ON #d (CUENTA);
    SELECT DISTINCT LTRIM(RTRIM(CUENTA)) AS CUENTA, LTRIM(RTRIM(AREA)) AS AREA, LTRIM(RTRIM(TELEFONO)) AS TELEFONO INTO #g
    FROM stg.CYBER_PHONE_G1 WHERE CUENTA IS NOT NULL;
    CREATE CLUSTERED INDEX IX ON #g (CUENTA, AREA, TELEFONO);

    SELECT @p_c = SUM(CASE WHEN p.TIPO = 'CUENTA' THEN 1 ELSE 0 END),
           @r_c = SUM(CASE WHEN p.TIPO = 'CUENTA' AND d.CUENTA IS NOT NULL THEN 1 ELSE 0 END),
           @p_d = SUM(CASE WHEN p.TIPO = 'DOMICILIO' THEN 1 ELSE 0 END),
           @r_d = SUM(CASE WHEN p.TIPO = 'DOMICILIO' AND d.DOM = ISNULL(p.VALOR, N'') THEN 1 ELSE 0 END),
           @p_t = SUM(CASE WHEN p.TIPO = 'TELEFONO' THEN 1 ELSE 0 END),
           @r_t = SUM(CASE WHEN p.TIPO = 'TELEFONO' AND g.CUENTA IS NOT NULL THEN 1 ELSE 0 END)
    FROM ops.ARRIBO_PENDIENTE p
    LEFT JOIN #d d ON d.CUENTA = p.CUENTA
    LEFT JOIN #g g ON p.TIPO = 'TELEFONO' AND g.CUENTA = p.CUENTA AND g.AREA = p.AREA AND g.TELEFONO = p.TELEFONO
    WHERE p.ID_CORRIDA = @id;
    SELECT @p_c = ISNULL(@p_c, 0), @r_c = ISNULL(@r_c, 0), @p_d = ISNULL(@p_d, 0), @r_d = ISNULL(@r_d, 0), @p_t = ISNULL(@p_t, 0), @r_t = ISNULL(@r_t, 0);
    SET @fin = CASE WHEN EXISTS (SELECT 1 FROM ops.BITACORA WHERE ID_CORRIDA = @id AND PASO = 'ARRIBO FIN') THEN 1 ELSE 0 END;

    /* Saldos del día, por cuenta: de las cuentas del SCBSDOS de ESTA corrida, cuántas tienen en DELQMST un DMHOSTUP
       del día de la corrida (o posterior). Así una segunda asignación del día (otro segmento) no se da por subida con
       los saldos de la primera. DMHOSTUP es solo fecha (horas en 0): cuando una cuenta ya venía en otra asignación
       anterior del mismo día no hay forma de distinguir cuál la subió, por eso:
         - si esa asignación anterior todavía no tiene sus saldos arriba, esta espera a que los tenga;
         - después se validan solo las cuentas que no venían en ella;
         - si todas venían en ella (mismo segmento dos veces), se avisa y se marca a mano:
           EXEC ops.sp_marcar_arribo <corrida>, 'SALDOS'; */
    DECLARE @usa_hostup BIT = CASE WHEN NULLIF(LTRIM(RTRIM(cfg.fn_param(@cliente, 'CYBER_HOSTUP_EXPR'))), N'') IS NULL THEN 0 ELSE 1 END,
            @pct_sdos DECIMAL(5,2) = ISNULL(TRY_CONVERT(DECIMAL(5,2), cfg.fn_param(@cliente, 'ARRIBO_SDOS_MIN_PCT')), 100),
            @n_sdos INT = 0, @n_hoy INT = 0, @ok_sdos BIT = 0, @f_corr DATE, @espera_de INT, @n_previas INT = 0, @previas NVARCHAR(400);
    IF @usa_hostup = 1
    BEGIN
        DECLARE @dia_corr DATE;
        SELECT @f_corr = FECHA_PROCESO, @dia_corr = CAST(INICIO AS DATE) FROM ops.CORRIDA WHERE ID_CORRIDA = @id;
        SELECT CUENTA INTO #s FROM ops.fn_arribo_cuentas_sdos(@id);
        CREATE UNIQUE CLUSTERED INDEX IX ON #s (CUENTA);
        /* Cuentas que ya venían en otra asignación OK anterior del mismo día */
        SELECT p.ID_CORRIDA, f.CUENTA INTO #prev
        FROM ops.CORRIDA p CROSS APPLY ops.fn_arribo_cuentas_sdos(p.ID_CORRIDA) f
        WHERE p.CLIENTE = @cliente AND p.PROCESO = 'ASIG' AND p.ESTATUS = 'OK' AND p.ID_CORRIDA < @id
          AND (p.FECHA_PROCESO = @f_corr OR CAST(p.INICIO AS DATE) = @dia_corr)      -- mismo día de base o corridas el mismo día (base atrasada)
          AND EXISTS (SELECT 1 FROM #s s WHERE s.CUENTA = f.CUENTA);
        SELECT @espera_de = MIN(pr.ID_CORRIDA) FROM #prev pr
        WHERE NOT EXISTS (SELECT 1 FROM ops.BITACORA b WHERE b.ID_CORRIDA = pr.ID_CORRIDA AND b.PASO = 'ARRIBO SALDOS' AND b.ESTATUS = 'OK');
        SELECT @n_previas = COUNT(DISTINCT CUENTA) FROM #prev;
        SELECT @previas = STRING_AGG(CAST(ID_CORRIDA AS VARCHAR(12)), ', ') FROM (SELECT DISTINCT ID_CORRIDA FROM #prev) z;
        SELECT @n_sdos = COUNT(*), @n_hoy = ISNULL(SUM(CASE WHEN h.FECHA >= @f_corr THEN 1 ELSE 0 END), 0)
        FROM #s s
        OUTER APPLY (SELECT MAX(f.FECHA) AS FECHA FROM stg.CYBER_DELQMST_ACT d CROSS APPLY ops.fn_fecha_hostup(d.HOSTUP) f
                     WHERE LTRIM(RTRIM(d.CUENTA)) = s.CUENTA) h
        WHERE NOT EXISTS (SELECT 1 FROM #prev pr WHERE pr.CUENTA = s.CUENTA);
        SET @ok_sdos = CASE WHEN @espera_de IS NULL AND @n_sdos > 0 AND 100.0 * @n_hoy >= @pct_sdos * @n_sdos THEN 1 ELSE 0 END;
        /* Mismo segmento dos veces el mismo día: no se puede validar por fecha. Se avisa una sola vez. */
        IF @hecho_s = 0 AND @fin = 0 AND @espera_de IS NULL AND @n_sdos = 0 AND @n_previas > 0
           AND NOT EXISTS (SELECT 1 FROM ops.BITACORA WHERE ID_CORRIDA = @id AND PASO = 'ARRIBO SALDOS' AND ESTATUS = 'AVISO')
        BEGIN
            SET @err = CONCAT(N'Las ', @n_previas, N' cuentas del SCBSDOS de la corrida ', @id, N' ya venían en la corrida ', @previas,
                              N' del mismo día. DMHOSTUP solo guarda la fecha, así que no se puede saber si este SCBSDOS ya se subió.');
            SET @acc = CONCAT(N'Cuando el equipo confirme que subió el SCBSDOS de la corrida ', @id, N', correr EXEC ops.sp_marcar_arribo ', @id,
                              N', ''SALDOS''; y el arribo automático sigue con los gescar, teléfonos, correos y SCBTEL.');
            EXEC ops.sp_log @id, 'ARRIBO SALDOS', 'AVISO', @n_previas, @err;
            EXEC mail.sp_hallazgo @id, N'Saldos por confirmar a mano (mismo segmento dos veces en el día)', @err, @acc;
        END;
    END;

    SET @ok_c = CASE WHEN @p_c = 0 OR 100.0 * @r_c / @p_c >= @min THEN 1 ELSE 0 END;
    SET @ok_d = CASE WHEN @p_d = 0 OR 100.0 * @r_d / @p_d >= @min THEN 1 ELSE 0 END;
    SET @ok_t = CASE WHEN @p_t = 0 OR 100.0 * @r_t / @p_t >= @min THEN 1 ELSE 0 END;
    /* Saldos arriba: validación del equipo por DMHOSTUP; sin ella, por cuentas y domicilios pendientes */
    SET @listo_s = CASE WHEN @fin = 1 OR EXISTS (SELECT 1 FROM ops.BITACORA WHERE ID_CORRIDA = @id AND PASO = 'ARRIBO SALDOS MANUAL') OR (@usa_hostup = 1 AND @ok_sdos = 1) OR (@usa_hostup = 0 AND @ok_c = 1 AND @ok_d = 1) THEN 1 ELSE 0 END;

    /* Recordatorio para subir los saldos: si todavía no están arriba, cada ARRIBO_RECORDATORIO_MIN minutos desde el aviso de
       archivos listos (o desde el último recordatorio), hasta ARRIBO_RECORDATORIO_MAX veces. 0 = sin recordatorio.
       No sale si la asignación espera a otra del día ni si los saldos se marcan a mano (ya hay hallazgo). */
    IF @listo_s = 0 AND @hecho_s = 0 AND @espera_de IS NULL AND NOT (@usa_hostup = 1 AND @n_sdos = 0 AND @n_previas > 0)
    BEGIN
        DECLARE @rec_min INT = ISNULL(TRY_CONVERT(INT, cfg.fn_param(@cliente, 'ARRIBO_RECORDATORIO_MIN')), 60),
                @rec_max INT = ISNULL(TRY_CONVERT(INT, cfg.fn_param(@cliente, 'ARRIBO_RECORDATORIO_MAX')), 8),
                @rec_n INT, @rec_ult DATETIME2(0), @rec_desde DATETIME2(0), @rec_json NVARCHAR(MAX), @rec_txt NVARCHAR(1000), @rec_car NVARCHAR(400);
        IF @rec_min > 0
        BEGIN
            SELECT @rec_n = COUNT(*), @rec_ult = MAX(FECHA) FROM ops.BITACORA WHERE ID_CORRIDA = @id AND PASO = 'ARRIBO RECORDATORIO';
            SET @rec_desde = ISNULL((SELECT MIN(FECHA) FROM ops.BITACORA WHERE ID_CORRIDA = @id AND PASO = 'AVISO ARCHIVOS'),
                                    (SELECT FIN FROM ops.CORRIDA WHERE ID_CORRIDA = @id));
            IF @rec_n < @rec_max AND @rec_desde IS NOT NULL AND DATEDIFF(MINUTE, ISNULL(@rec_ult, @rec_desde), SYSDATETIME()) >= @rec_min
            BEGIN
                SET @rec_txt = CASE WHEN @usa_hostup = 1
                                    THEN CONCAT(@n_hoy, N' de ', @n_sdos, N' cuentas del SCBSDOS con los saldos del día en CYBER (faltan ', @n_sdos - @n_hoy, N')')
                                    ELSE CONCAT(N'Cuentas que todavía no están en CYBER: ', @p_c - @r_c, N' de ', @p_c, N' · domicilios pendientes: ', @p_d - @r_d, N' de ', @p_d) END;
                SET @rec_car = ISNULL(cfg.fn_param(@cliente, 'RUTA_SALIDA'), N'C:\Confidencial\BANBAJ\486\SALIDAS\');
                IF RIGHT(@rec_car, 1) <> N'\' SET @rec_car += N'\';
                SET @rec_car = CONCAT(@rec_car, (SELECT CONVERT(CHAR(8), FECHA_PROCESO, 112) FROM ops.CORRIDA WHERE ID_CORRIDA = @id), N'_corrida', @id, N'\');
                SET @rec_json = (SELECT @rec_txt AS AVANCE, @rec_car AS CARPETA, @rec_n + 1 AS NUM, CONVERT(CHAR(5), @rec_desde, 108) AS DESDE,
                                        N'Subir SCBSDOS.TXT de la carpeta con el cargador de CYBER. En cuanto se ven los saldos, el job manda los gescar y sigue con la depuración de teléfonos.' AS SIGUE
                                 FOR JSON PATH, WITHOUT_ARRAY_WRAPPER);
                BEGIN TRY
                    EXEC mail.sp_enviar @plantilla = 'RECORDATORIO_SALDOS_486', @id_corrida = @id, @valores = @rec_json;
                    EXEC ops.sp_log @id, 'ARRIBO RECORDATORIO', 'OK', @n_hoy, @rec_txt;
                END TRY
                BEGIN CATCH
                    SET @err = ERROR_MESSAGE();
                    EXEC ops.sp_log @id, 'ARRIBO RECORDATORIO', 'ERROR', NULL, @err;
                END CATCH;
            END;
        END;
    END;

    /* 1. Saldos arriba: se marca el paso y salen los gescar de nuevas y reasignadas */
    IF @listo_s = 1 AND @hecho_s = 0
    BEGIN
        SET @acc = CONCAT(N'Saldos del día en CYBER',
                          CASE WHEN @fin = 1 THEN N' (arribo marcado como terminado)'
                               WHEN EXISTS (SELECT 1 FROM ops.BITACORA WHERE ID_CORRIDA = @id AND PASO = 'ARRIBO SALDOS MANUAL') THEN N' (marcado a mano con ops.sp_marcar_arribo)'
                               WHEN @usa_hostup = 1 THEN CONCAT(N': ', @n_hoy, N' de ', @n_sdos, N' cuentas de esta asignación con DMHOSTUP del día',
                                                                CASE WHEN @n_previas > 0 THEN CONCAT(N' (', @n_previas, N' más ya venían en la corrida ', @previas, N')') ELSE N'' END)
                               ELSE N' (por cuentas y domicilios pendientes)' END);
        EXEC ops.sp_log @id, 'ARRIBO SALDOS', 'OK', @n_hoy, @acc;
        SET @hecho_s = 1;
        /* Gescar sin teléfono: sale de nuestros teléfonos y va junto con los de nuevas y reasignadas */
        SET @acc = ISNULL(cfg.fn_param(@cliente, 'ARCHIVOS_DESPUES_SALDOS'), N'GESCAR_NVA,GESCAR_REA,GESCAR_SINTEL,GESCAR_TEL_ERRONEO');
        IF NOT EXISTS (SELECT 1 FROM STRING_SPLIT(@acc, N',') WHERE UPPER(LTRIM(RTRIM(value))) = N'GESCAR_SINTEL')
            SET @acc += N',GESCAR_SINTEL';
        IF NOT EXISTS (SELECT 1 FROM STRING_SPLIT(@acc, N',') WHERE UPPER(LTRIM(RTRIM(value))) = N'GESCAR_TEL_ERRONEO')
            SET @acc += N',GESCAR_TEL_ERRONEO';
        IF @hecho_g = 0
        BEGIN
            BEGIN TRY
                EXEC ops.sp_generar_salida @id, 'GESCAR_SINTEL';
            END TRY
            BEGIN CATCH
                SET @err = ERROR_MESSAGE();
                EXEC ops.sp_log @id, 'GESCAR SIN TELEFONO', 'ERROR', NULL, @err;
                SET @hecho_g = 1;
            END CATCH;
        END;
        EXEC ops.sp_exportar_auto @id, @solo = @acc;
        IF @hecho_g = 0
        BEGIN
            DECLARE @sintel INT = (SELECT COUNT(*) FROM ops.SALIDA_LINEA WHERE ID_CORRIDA = @id AND ARCHIVO = 'GESCAR_SINTEL');
            SET @err = CONCAT(N'Cuentas nuevas o reasignadas sin teléfono en nuestro archivo: ', @sintel,
                              CASE WHEN @sintel > 0 THEN N' · SCBACTH_SINTEL.TXT va con los gescar de nuevas y reasignadas' ELSE N'' END);
            EXEC ops.sp_log @id, 'GESCAR SIN TELEFONO', 'OK', @sintel, @err;
            SET @hecho_g = 1;
            DECLARE @telerr INT = (SELECT COUNT(*) FROM ops.SALIDA_LINEA WHERE ID_CORRIDA = @id AND ARCHIVO = 'GESCAR_TEL_ERRONEO');
            IF @telerr > 0
            BEGIN
                SET @err = CONCAT(N'Teléfonos erróneos nuevos: ', @telerr, N' · SCBACTH_TELERR.TXT va con los gescar de nuevas y reasignadas');
                EXEC ops.sp_log @id, 'GESCAR TEL ERRONEO', 'OK', @telerr, @err;
            END;
        END;
        SET @res += N'SALDOS OK · ';
        /* Con los saldos arriba las cuentas nuevas ya existen en CYBER: se vuelven a bajar ESTATUS, ABAN_SR… para las vistas de usuarios */
        BEGIN TRY
            EXEC ops.sp_vistas_usuario_refrescar @id, 'VISTAS USUARIO SALDOS';
        END TRY
        BEGIN CATCH
            SET @err = ERROR_MESSAGE();
            EXEC ops.sp_log @id, 'VISTAS USUARIO SALDOS', 'ERROR', NULL, @err;
        END CATCH;
    END;
    /* 2. Depuración de teléfonos (con los saldos arriba; si la remesa cuadra, sale el aviso para subir el SCBTEL) */
    IF @hecho_s = 1 AND @hecho_t = 0
    BEGIN
        BEGIN TRY
            EXEC ops.sp_arribar_cyber @id, 'TELEFONOS';
            SET @res += N'TELEFONOS OK · ';
        END TRY
        BEGIN CATCH
            SET @res += N'TELEFONOS ERROR · ';
            SET @err = ERROR_MESSAGE();
            SET @acc = CONCAT(N'No subir el SCBTEL todavía. Corregir la causa (si la remesa no cuadró, revisar RCVRY.JSP_TAB_TEL_REMESA_486 contra sub_mst.TXT) y correr EXEC ops.sp_arribar_cyber ', @id,
                              N', ''TELEFONOS''; (con @solo_mostrar = 1 se ven los bloques sin ejecutar). Los correos esperan a que esta depuración quede bien. El job no lo reintenta solo.');
            EXEC mail.sp_hallazgo @id, N'Depuración de teléfonos en CYBER con error', @err, @acc;
        END CATCH;
    END;
    DECLARE @tel_ok BIT = CASE WHEN EXISTS (SELECT 1 FROM ops.BITACORA WHERE ID_CORRIDA = @id AND PASO = 'ARRIBO TELEFONOS' AND ESTATUS = 'OK') THEN 1 ELSE 0 END;
    /* 3. Depuración de correos, después de la de teléfonos */
    IF @tel_ok = 1 AND @hecho_c = 0
    BEGIN
        BEGIN TRY
            EXEC ops.sp_arribar_cyber @id, 'CORREOS';
            SET @res += N'CORREOS OK · ';
        END TRY
        BEGIN CATCH
            SET @res += N'CORREOS ERROR · ';
            SET @err = ERROR_MESSAGE();
            SET @acc = CONCAT(N'Corregir la causa y correr EXEC ops.sp_arribar_cyber ', @id, N', ''CORREOS''; (con @solo_mostrar = 1 se ven los bloques sin ejecutar). El job no lo reintenta solo.');
            EXEC mail.sp_hallazgo @id, N'Depuración de correos en CYBER con error', @err, @acc;
        END CATCH;
    END;
    /* 4. SCBTEL arriba: los teléfonos nuevos ya están en PHONE_G1 (sin nuevos no hay nada que esperar). Solo cuenta si la
          depuración de teléfonos quedó OK en una vuelta anterior, cuando lo pendiente ya son los nuevos. */
    IF @hecho_t = 1 AND @tel_ok = 1 AND @hecho_b = 0 AND (@fin = 1 OR @ok_t = 1)
    BEGIN
        SET @acc = CONCAT(N'SCBTEL arriba: ', @r_t, N' de ', @p_t, N' teléfonos nuevos en PHONE_G1');
        EXEC ops.sp_log @id, 'ARRIBO SCBTEL', 'OK', @r_t, @acc;
        SET @hecho_b = 1;
        SET @res += N'SCBTEL OK · ';
    END;

    EXEC ops.sp_arribo_posterior @id;              -- blanqueo de status y confirmación de la asignación
    SET @resultado = CASE WHEN @res <> N'' THEN RTRIM(LEFT(@res, LEN(@res) - 1))
                          WHEN @hecho_s = 0 AND @espera_de IS NOT NULL THEN CONCAT(N'ESPERANDO SALDOS DE LA CORRIDA ', @espera_de)
                          WHEN @hecho_s = 0 AND @usa_hostup = 1 AND @n_sdos = 0 AND @n_previas > 0 THEN N'SALDOS POR MARCAR A MANO'
                          WHEN @hecho_s = 0 THEN N'ESPERANDO SALDOS'
                          WHEN @tel_ok = 0 THEN N'DEPURACION DE TELEFONOS CON ERROR'
                          WHEN @hecho_b = 0 THEN N'ESPERANDO SCBTEL'
                          ELSE N'ESPERANDO ARRIBO' END;
    SELECT @resultado AS ARRIBO, @id AS CORRIDA,
           CASE WHEN @usa_hostup = 1 THEN CONCAT(@n_hoy, N' de ', @n_sdos) END AS SALDOS_DEL_DIA_EN_CYBER,
           CONCAT(@r_c, N' de ', @p_c) AS CUENTAS_PENDIENTES_EN_CYBER, CONCAT(@r_d, N' de ', @p_d) AS DOMICILIOS_PENDIENTES_EN_CYBER,
           CONCAT(@r_t, N' de ', @p_t) AS TELEFONOS_PENDIENTES_EN_PHONE_G1;
END;
GO
