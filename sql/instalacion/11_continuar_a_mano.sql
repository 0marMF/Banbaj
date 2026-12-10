USE [BNABAJ_486];
/* =====================================================================
   Continuar a mano la actualización y la asignación (job apagado)
   ---------------------------------------------------------------------
   Si corres a mano ops.sp_actualizacion_486 o ops.sp_asignacion_486 con
   el job apagado, lo que sigue después de la corrida lo hace el job en
   cada vuelta. Este script hace esa parte sin arrancar corridas nuevas:

   Actualización -> cuadre de pagos contra CYBER: espera a que los pagos
                    del SCBPAG se vean en CYBER; a la hora límite
                    (CUADRE_PAGOS_HORA_LIMITE, 17:00) cierra el cuadre y
                    avisa lo que no subió. Después refresca las vistas.
   Asignación    -> arribo de cada asignación del día: saldos arriba ->
                    gescar de nuevas, reasignadas y sin teléfono ->
                    depuración de teléfonos -> SCBTEL -> correos -> correo
                    de fin de asignación. Mientras los saldos no se vean
                    en CYBER, manda el recordatorio para subirlos
                    (ARRIBO_RECORDATORIO_MIN, cada 60 minutos).

   Córrelo cada vez que el equipo suba algo a CYBER (o cada 30 minutos)
   hasta que la columna SIGUE diga TERMINADO. No repite lo que ya quedó OK.
   Pon en @fecha la FECHA_PROCESO de las corridas (NULL = hoy).
   ===================================================================== */
DECLARE @fecha DATE = NULL;          -- ej. '2026-12-10'

EXEC ops.sp_continuar_a_mano @fecha = @fecha;

/* Detalle del día: los pasos del arribo y del cuadre de cada corrida */
SET @fecha = ISNULL(@fecha, CAST(GETDATE() AS DATE));
SELECT c.ID_CORRIDA, c.PROCESO, b.FECHA, b.PASO, b.ESTATUS, b.REGISTROS, b.MENSAJE
FROM ops.CORRIDA c
JOIN ops.BITACORA b ON b.ID_CORRIDA = c.ID_CORRIDA
WHERE c.CLIENTE = '486' AND c.FECHA_PROCESO = @fecha AND c.ESTATUS = 'OK'
  AND (b.PASO LIKE 'ARRIBO%' OR b.PASO LIKE 'GESCAR%' OR b.PASO LIKE 'CUADRE%' OR b.PASO LIKE 'EXPORTAR%'
       OR b.PASO LIKE 'AVISO%' OR b.PASO LIKE 'TEL%' OR b.PASO LIKE 'BLANQUEO%' OR b.PASO LIKE 'CONFIRMACION%' OR b.PASO LIKE 'VISTAS%')
ORDER BY c.ID_CORRIDA, b.ID;

/* Qué significa la respuesta
   ACTUALIZACION_CUADRE_PAGOS
     ESPERANDO PAGOS EN CYBER (x de y)  todavía no se ven todos los pagos; se vuelve a revisar
     PAGOS CUADRADOS / CUADRE TERMINADO todos los pagos del SCBPAG están en CYBER
     PAGOS SIN SUBIR: n                 a la hora límite faltaban pagos: llegó un hallazgo con la lista
     CUADRE AUTOMATICO APAGADO          parámetro CUADRE_AUTOMATICO = 0
   ASIGNACION_ARRIBO (una por asignación del día)
     ESPERANDO SALDOS                   el SCBSDOS todavía no se ve en CYBER (sale el recordatorio)
     SALDOS OK · ...                    salieron los gescar y se hizo la depuración de teléfonos
     ESPERANDO SCBTEL                   falta subir el SCBTEL (llegó el aviso para subirlo)
     DEPURACION DE TELEFONOS CON ERROR  revisar el hallazgo; no se sube el SCBTEL
     ARRIBO AUTOMATICO TERMINADO        ya se mandó el correo de fin de asignación
     ARRIBO AUTOMATICO APAGADO          parámetro ARRIBO_AUTOMATICO = 0 */
