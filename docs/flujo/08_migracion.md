# 08 · Migración (una sola vez)

![Migración](img/08_migracion.png)

Fuente: [`mmd/08_migracion.mmd`](mmd/08_migracion.mmd) · Código: `cyber/486/EXPORTAR_MIGRACION.prg` y `ops.sp_migrar_486` en `sql/80_sp_migracion.sql` · Paso a paso: `docs/MIGRACION_PASO_A_PASO_486.md`

1. **FoxPro** exporta 12 DBF a `C:\MIGRA486\` solo con los campos que se usan. Antes de escribir cada CSV cambia las comillas dobles por sencillas y los saltos de línea por espacios, porque FoxPro no los escapa y SQL Server rechaza el archivo.
2. **`ops.sp_migrar_486 @carpeta`** lee cada CSV con `ops.sp_mig_leer` (`BULK INSERT FORMAT = 'CSV'` a `stg.MIG_<fuente>`, todas las columnas texto) y regresa archivos leídos, destinos y avisos, sin escribir.
3. **Llave única (riesgo):** si el DAT trae una CUENTA vacía o repetida, o un riesgo TDC vacío, de más de 20 caracteres o repetido, no carga nada (50913) y la revisión lista los casos para corregirlos en FoxPro.
4. **Con `@confirmar = 1`** carga todo en una transacción: DAT; histórico (activas del DAT y periodos anteriores de historia.dbf, con NVA/REA por orden de FE_ASIG y los datos en `DATOS_BAJA`; sus fechas de asignación, reasignación y retiro quedan vacías); consecutivo de folios; pagos; etiquetas y exclusiones. `@reemplazar = 1` sobrescribe; `@solo` carga una parte.
5. **Histórico por riesgo:** entra con la llave por riesgo y la cuenta de FoxPro en `CTA_BANCO`. historia.dbf no trae segmento: un renglón es TDC si su cuenta trae letras (la cuenta armada lleva el RFC). Un renglón TDC sin riesgo toma el de su cuenta armada en el DAT o en otro renglón. Por riesgo, solo el periodo más reciente reusa folio (`REUSA_FOLIO = 1`); los anteriores se conservan con 0 y nunca se usan para repartir folios.
6. Al final, el DAT pasa a la llave por riesgo (`ops.sp_llave_riesgo_migrar`) y la ETIQUETA6 que viene de DAT.DBF se conserva; CYBER solo completa las cuentas que la traen vacía.

PURGA, DEVOL, TELBAJ, PNC y LADA no se migran.

**Para cambiar:** una columna nueva se agrega en `laF[n, 3]` del `.prg` (guárdalo en cp1252 con CRLF) y se mapea en el bloque de su fuente en `ops.sp_migrar_486`. Pruebas: `tests/prueba_migracion.sql`.
