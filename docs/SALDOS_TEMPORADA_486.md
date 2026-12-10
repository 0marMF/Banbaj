# Saldos de temporada (descuentos navideños) · REQ 2026-091785/787

Estado: **implementado** (`sql/24_sp_temporada.sql`), con las respuestas de Cristian Zacarias del 08/12/2026. Se enciende a mano con el parámetro `SALDOS_TEMPORADA`.

## Regla

De noviembre a febrero el banco manda en las bases maestras de **TDC y Consumo** un descuento por mes y **no manda columna de plazos**. SALDO1, SALDO2 y SALDO3 del DAT (y U1ACTASIG, U1VDOASIG, U1MINASIG y U1USO1-3 en CYBER) quedan así:

| Mes de la corrida | SALDO1 | SALDO2 | SALDO3 |
| --- | --- | --- | --- |
| Noviembre | columna habitual de 1 pago | columna de DICIEMBRE | 0 |
| Diciembre | columna de DICIEMBRE | columna de ENERO | 0 |
| Enero | columna de ENERO | columna de FEBRERO | 0 |
| Febrero | columna de FEBRERO | 0 | 0 |
| Marzo en adelante (regla habitual) | columna habitual de 1 pago | columna de plazos | SALDO2 / 3 |

Columnas, tal como vienen en las bases:

| Base | Columna habitual (noviembre) | Columna del mes |
| --- | --- | --- |
| TDC | `MONTO A CUBRIR 1 PAGO LIQUIDACION` | `MONTO A CUBRIR 1 PAGO LIQUIDACION DICIEMBRE` / `ENERO` / `FEBRERO` |
| Consumo | `MONTO A 1 PAGO LIQUIDACION` | `MONTO A 1 PAGO LIQUIDACION DICIEMBRE` / `ENERO` / `FEBRERO` |

- La columna del mes se arma con la columna de SALDO1 de la matriz + un espacio + el mes. Si el banco cambia el nombre de la columna habitual (con `cfg.sp_layout_cambiar`), la del mes se busca con el nombre nuevo.
- Un descuento vacío o en cero va en **0**.
- **Hipotecario no entra.**
- Aplica a **todas las cuentas** que vienen en la base.
- **El mes es el de la fecha de la corrida.** Si la base de noviembre se procesa en diciembre, se toman las columnas de diciembre. Con `SALDOS_TEMPORADA_HORA_CAMBIO` (por ejemplo `15:00`), el último día del mes una corrida que empieza a esa hora o después ya toma el mes siguiente ("el 30 de noviembre por la tarde ya es diciembre").

## Dónde se aplica

| Momento | Qué pasa |
| --- | --- |
| **Asignación** (al leer la base) | SALDO1 y SALDO2 salen de las columnas del mes. Ya no se exige la columna de plazos. Las cuentas nuevas y las que ya estaban y vienen en la base toman los valores nuevos y viajan a CYBER en el SCBSDOS. |
| **Asignación** (después de la homologación) | SALDO3 = 0 y los vacíos en 0 (la homologación habitual pone SALDO3 = SALDO2 / 3). |
| **Actualización** (cada día) | Recalcula SALDO1-3 de las cuentas de TDC y Consumo con su último renglón de la base maestra y el mes de la corrida. Así, al cambiar de mes, los descuentos cambian aunque todavía no llegue base maestra. Solo las cuentas que cambian suben a CYBER, en el script `ACT_PVS_REE`, con el mismo formato del SCBSDOS. |

Cada asignación deja en `ops.TEMPORADA_SALDOS` qué columnas tomó cada base, y en la bitácora el paso `SALDOS TEMPORADA`. Las cuentas que cambia la actualización quedan en `ops.TEMPORADA_CAMBIO`.

## Avisos

| Situación | Qué pasa |
| --- | --- |
| `SALDOS_TEMPORADA = 0` y la base trae columnas de mes | Se usan las columnas habituales; aviso en la bitácora (`SALDOS TEMPORADA`) con el comando para encenderla. |
| `SALDOS_TEMPORADA = 1` en un mes que no es de temporada (marzo) | Se usan las columnas habituales; aviso con el comando para apagarla. |
| Encendida y no viene la columna del mes (diciembre, enero o febrero) | SALDO1 sale de la columna habitual y queda aviso. |
| Encendida y no viene la columna del mes siguiente | SALDO2 queda en 0 y queda aviso. |

`ops.sp_diagnostico` muestra si está encendida, el mes de hoy, si es de temporada y qué columnas tomó la última asignación de cada base.

## Operación

```sql
USE [BNABAJ_486];
-- Encender (inicio de temporada; el banco la contempla de noviembre a febrero)
UPDATE cfg.PARAMETRO SET VALOR = N'1' WHERE CLIENTE = '486' AND CLAVE = 'SALDOS_TEMPORADA';
-- Apagar (al terminar febrero; Cristian avisa una semana antes del cierre de febrero si se le pide)
UPDATE cfg.PARAMETRO SET VALOR = N'0' WHERE CLIENTE = '486' AND CLAVE = 'SALDOS_TEMPORADA';
-- Opcional: el último día del mes, desde las 15:00 ya cuenta el mes siguiente
UPDATE cfg.PARAMETRO SET VALOR = N'15:00' WHERE CLIENTE = '486' AND CLAVE = 'SALDOS_TEMPORADA_HORA_CAMBIO';
-- Qué tomó cada base
SELECT * FROM ops.TEMPORADA_SALDOS ORDER BY ID_CORRIDA DESC;
```

| Parámetro | De fábrica | Para qué |
| --- | --- | --- |
| `SALDOS_TEMPORADA` | `0` | 1 = temporada encendida (se prende y se apaga a mano) |
| `SALDOS_TEMPORADA_MESES` | `NOVIEMBRE,DICIEMBRE,ENERO,FEBRERO` | Meses de la temporada, en orden. Para otra campaña (el banco avisa con anticipación) se cambian aquí |
| `SALDOS_TEMPORADA_ARCHIVOS` | `MAESTRA_TDC,MAESTRA_CONSUMO` | Bases a las que aplica |
| `SALDOS_TEMPORADA_HORA_CAMBIO` | vacío | Hora desde la que el último día del mes ya cuenta como el mes siguiente |

- La semilla conserva el valor que ya tenían `SALDOS_TEMPORADA`, `SALDOS_TEMPORADA_MESES`, `SALDOS_TEMPORADA_ARCHIVOS` y `SALDOS_TEMPORADA_HORA_CAMBIO` (desde el 09/12/2026). En una instalación nueva quedan con los valores de la tabla.
- Antes de encenderla por primera vez, conviene revisar en CYBER el tipo de dato de `U1ACTASIG`, `U1VDOASIG`, `U1MINASIG` y `U1USO1-3` de `RCVRY.UDA1` (la actualización les escribe el mismo texto que el SCBSDOS):
  ```sql
  SELECT * FROM OPENQUERY([CYBER], 'select column_name, data_type, data_length from all_tab_columns
   where owner = ''RCVRY'' and table_name = ''UDA1'' and column_name in (''U1ACTASIG'',''U1VDOASIG'',''U1MINASIG'',''U1USO1'',''U1USO2'',''U1USO3'')');
  ```
- Al banco solo hay que notificarle los procesos concluidos, como siempre.

## Respuestas de Cristian (08/12/2026)

| # | Pregunta | Respuesta |
| --- | --- | --- |
| 1 | ¿Quién avisa el inicio y el fin? | La temporada es de noviembre a febrero: desde la primera base maestra de noviembre hasta la última de febrero, y se identifica por los campos que agrega el banco. Si se les pide, avisan por correo una semana antes del cierre de febrero 2027. |
| 2 | Noviembre sin columna NOVIEMBRE | SALDO1 = la columna habitual (son los descuentos que se planchan habitualmente); SALDO2 = DICIEMBRE. |
| 3 | ¿Siempre diciembre a febrero? | La campaña navideña siempre es de noviembre a febrero. |
| 4 | ¿Otra temporada en el año? | Puede haber otra; el banco la notifica con antelación y los campos que se usarían. |
| 5 | ¿En marzo regresa la regla habitual? | Sí. |
| 6 | ¿La columna habitual trae lo mismo que la del mes? | No. Se toma la del mes en curso (habitual en noviembre, DICIEMBRE en diciembre…). |
| 7 | Columnas de enero y febrero | Las columnas de la temporada no cambian hasta febrero; mismo layout. |
| 8 | ¿Siguen llegando las habituales (1 pago y plazos)? | No hay columna de plazos en la temporada; solo descuento por mes. |
| 9 | Nombres de las columnas | Se mantienen igual. Consumo: `MONTO A 1 PAGO LIQUIDACION`; TDC: `MONTO A CUBRIR 1 PAGO LIQUIDACION`; y la del mes en curso con el mes al final. |
| 10 | Descuento vacío o en cero | $0, como habitualmente. |
| 11 | Columnas de porcentaje | Son para sus herramientas (mail, SMS); no aplican a SERTEC. |
| 12 | ¿Hipotecario? | Solo TDC y Consumo. |
| 13 | ¿Todas las cuentas? | Todas las que vengan pobladas. |
| 14 | ¿Actualizar las cuentas ya asignadas? | Sí, cada que lleguen bases maestras. |
| 15 | ¿También en la actualización de saldos? | Sí, en la asignación y durante el mes con saldos. |
| 16 | Base de un mes procesada el mes siguiente | Se usan los campos del mes en que se procesa; el 30 de noviembre por la tarde ya se puede actualizar para diciembre. |
| 17 | ¿Reporte de los saldos enviados? | Solo la notificación de los procesos concluidos. |

Las preguntas completas se enviaron el 06/12/2026 (correo "RE: ACTUALIZACION_SALDO1_SALDO2_SALDO3_DEL DAT 486").
