# Saldos de temporada (REQ 2026-091785/787): preguntas para Cristian

Estado: **en pausa, sin implementar.** Antes de programarlo hay que confirmar la regla completa con el banco.

## Lo que sabemos

- El correo pide: en diciembre SALDO1 = columna de DICIEMBRE y SALDO2 = ENERO; en enero SALDO1 = ENERO y SALDO2 = FEBRERO; en febrero solo FEBRERO (SALDO2 y SALDO3 en 0); SALDO3 = 0 durante la temporada; en marzo regresan las columnas habituales.
- La base de noviembre (corte 31-10-2026) trae, además de las habituales, columnas de DICIEMBRE, ENERO y FEBRERO:
  - TDC: "MONTO A CUBRIR 1 PAGO LIQUIDACION <MES>".
  - Consumo: "MONTO A 1 PAGO LIQUIDACION <MES>".
- La base de diciembre trae DICIEMBRE, ENERO y FEBRERO (no MARZO).
- No hay ejemplo de la base de Hipotecario.

## Propuesta de regla (por confirmar)

Un parámetro que se enciende a mano, `ASIG_SALDOS_TEMPORADA` (0/1). El mes sale de la fecha de la corrida.

| Asignación con el ajuste encendido | La base trae | SALDO1 | SALDO2 | SALDO3 |
| --- | --- | --- | --- | --- |
| Finales de noviembre | DIC, ENE, FEB | columna habitual | DICIEMBRE | 0 |
| Diciembre | DIC, ENE, FEB | DICIEMBRE | ENERO | 0 |
| Enero | ENE, FEB | ENERO | FEBRERO | 0 |
| Febrero | FEB | FEBRERO | 0 | 0 |
| Apagado | habituales | 1 pago | plazos | SALDO2 / 3 |

- SALDO1: columna del mes actual si viene; si no, la habitual.
- SALDO2: columna del mes siguiente si viene; si no, 0.
- Encendido sin ninguna columna de mes en la base: aviso en bitácora y en `ops.sp_diagnostico`.

## Preguntas

**Asunto:** REQ 2026-091785/787 – Dudas sobre la lógica de saldos de temporada (SALDO1, SALDO2, SALDO3)

Hola Cristian, buen día.

Antes de programar el cambio de saldos de temporada que solicitaste, queremos confirmar la regla completa para que funcione igual en todos los casos. Tomamos como referencia la base maestra de noviembre (corte 31-10-2026) y lo que nos indicaste para diciembre, enero y febrero.

### Inicio y fin de la temporada

1. ¿Quién nos avisa cuándo empieza y cuándo termina la temporada, y con cuánta anticipación? ¿Será siempre por correo de ustedes?
2. Si la temporada se activa a finales de noviembre y la base maestra no trae columnas con NOVIEMBRE en el nombre (solo DICIEMBRE, ENERO y FEBRERO), ¿qué columna va en SALDO1: la habitual "MONTO A CUBRIR 1 PAGO LIQUIDACION" (TDC) / "MONTO A 1 PAGO LIQUIDACION" (Consumo), o la de DICIEMBRE? ¿Y en SALDO2 va DICIEMBRE?
3. ¿La temporada siempre es diciembre, enero y febrero, o puede haber campañas con otros meses, más meses o menos meses (por ejemplo, solo diciembre y enero, o de noviembre a marzo)?
4. ¿Puede haber más de una temporada al año (por ejemplo, otra campaña a mitad de año)?
5. Al terminar la temporada (marzo), ¿regresamos a la regla habitual: SALDO1 = columna de 1 pago, SALDO2 = columna de plazos y SALDO3 = SALDO2 / 3?

### Columnas de la base maestra

6. En la base de cada mes, ¿la columna habitual de 1 pago trae el mismo monto que la columna del mes en curso? Por ejemplo, en la base de diciembre, ¿"MONTO A CUBRIR 1 PAGO LIQUIDACION" es igual a "MONTO A CUBRIR 1 PAGO LIQUIDACION DICIEMBRE"? Si no son iguales, ¿cuál debemos tomar?
7. ¿Qué columnas de mes traerán las bases de enero y febrero? Entendemos que enero trae ENERO y FEBRERO, y febrero solo FEBRERO. ¿Es correcto?
8. Durante la temporada, ¿siguen llegando las columnas habituales (1 pago y plazos)?
9. ¿Los nombres de las columnas se mantendrán exactamente igual que en la base de noviembre? Para Consumo, el archivo trae "MONTO A 1 PAGO LIQUIDACION <MES>" y en el correo aparece "MONTO A CUBRIR 1 PAGO LIQUIDACION <MES>". ¿Cuál es el correcto?
10. Si una cuenta trae vacía o en cero la columna del mes, ¿qué debemos poner en el saldo: cero, la columna habitual u otro valor?
11. Las columnas de porcentaje ("% LIQUIDACION 1 PAGO <MES>", "%_PAGO_CARTA_<MES>"), ¿se usan para algo o solo son informativas?

### Alcance

12. ¿El cambio aplica para TDC y Consumo únicamente, o también para Hipotecario? Si aplica a Hipotecario, ¿nos pueden compartir un ejemplo de su base maestra con los encabezados de temporada?
13. ¿El cambio aplica a todas las cuentas de la base o solo a algunas (por producto, bucket, tramo, enfoque de liquidación u otro criterio)?
14. Para las cuentas que ya teníamos asignadas, ¿también debemos actualizar SALDO1, SALDO2 y SALDO3 con la regla de temporada en la asignación?
15. ¿El cambio aplica solo en la asignación, o también en la actualización de saldos que recibimos durante el mes?

### Fechas y entregas

16. Si la base de un mes nos llega o la procesamos en los primeros días del mes siguiente (por ejemplo, la base de noviembre el 1 de diciembre), ¿qué mes debemos usar para elegir las columnas: el del corte de la base o el de la fecha en que se asigna?
17. ¿Es necesario que les avisemos o les mandemos algún reporte de los saldos enviados en cada asignación de temporada?

Con estas respuestas dejamos la regla documentada y la probamos antes de activarla. Si es más fácil, podemos verlo en una llamada corta.

Gracias, saludos.

Omar Mora Flores
SERTEC
