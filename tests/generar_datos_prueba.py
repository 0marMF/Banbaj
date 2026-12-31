"""Genera archivos de prueba con datos FICTICIOS y los encabezados reales del banco.

Uso: python tests/generar_datos_prueba.py tests/datos

Estructura:
  asig/      bases maestras TDC y Consumo (asignación del 02/11/2026)
  act_ok/    saldos TDC, saldos Consumo y pagos (actualización del 03/11/2026)
  act_neg/   pagos con un importe negativo (la actualización debe cancelarse)
"""
import csv
import datetime as dt
import json
import sys
from pathlib import Path

AQUI = Path(__file__).resolve().parent
FECHA_ENC = "31/10/2026"


def escribir(ruta, encabezados, filas):
    ruta.parent.mkdir(parents=True, exist_ok=True)
    # SQL Server en Linux no admite CODEPAGE en BULK INSERT y lee los archivos como OEM (437; no tiene Ó mayúscula).
    # En producción (Windows) los CSV de Excel vienen en Windows-1252 y se leen con CODEPAGE='ACP'.
    with open(ruta, "w", encoding="cp437", errors="replace", newline="") as f:
        w = csv.writer(f, lineterminator="\n")
        w.writerow(encabezados)
        for fila in filas:
            w.writerow([fila.get(h, "") for h in encabezados])


def main(destino):
    destino = Path(destino)
    enc = json.loads((AQUI / "encabezados_maestras.json").read_text(encoding="utf-8"))
    tdc_h = [h.replace("{F}", FECHA_ENC) for h in enc["TDC"]]
    con_h = [h.replace("{F}", FECHA_ENC) for h in enc["CONSUMO"]]
    F = FECHA_ENC

    def tdc(prime, acc, nombre, sdo_act, sdo_vdo, tramo, estatus, cosecha="", tel="", enfoque="", cp="06600", email1="", email2="", plan="NO APLICA"):
        return {
            "PRIME+4DIG": prime, "ACC_NUM": acc, "NAME2": nombre, "Tipo de TDC": "CLASICA", "GARANTIZADA": "0",
            f"Dias Vencidos VEN4/CCAS {F}": "120", "RFC": "XAXX010101000",
            f"Pago mínimo {F}": "150.00", f"Saldo PRIME total asignado al {F}": sdo_vdo,
            f"Saldo actualizado VEN4/CCAS al {F}": sdo_act,
            "MONTO A CUBRIR 1 PAGO LIQUIDACION": "3000.00", "MONTO A CUBRIR PLAZOS PAGO LIQUIDACION": "4500.00",
            # Temporada de descuentos (REQ 2026-091785/787): descuento por mes
            "MONTO A CUBRIR 1 PAGO LIQUIDACION DICIEMBRE": "2500.00", "MONTO A CUBRIR 1 PAGO LIQUIDACION ENERO": "2600.00",
            "MONTO A CUBRIR 1 PAGO LIQUIDACION FEBRERO": "2700.00",
            "ENFOQUE_LIQUIDACION_1_PAGO": enfoque, "TEL_CERT": tel, "CALLE": "CALLE FICTICIA 1", "COL": "Colonia Prueba",
            "CIUDAD": "Ciudad Prueba", "ESTADO": "CDMX", "CP": cp,
            f"Estatus al {F}": estatus, f"Tramo {F}": tramo, "COSECHAS": cosecha, "EMAIL 1": email1, "EMAIL 2": email2,
            "ENFOQUE_PLAN DE PAGOS": plan,
        }

    escribir(destino / "asig" / "BASE MAESTRA_TARJETA 31-10-2026 - SERTEC.csv", tdc_h, [
        tdc("10000000011111", "1000000001", "CLIENTE PRUEBA UNO", "1000.00", "1100.00", "45", "VEN4", "COSECHA 2", "5599999999",
            plan="APLICA PLAN DE PAGOS"),
        tdc("10000000033333", "1000000003", "CLIENTE PRUEBA TRES", "0", "750.00", "45", "VEN4", tel="477-123-4567",
            email1=" Persona.Tres@Correo.COM ", email2="notiene@hotmail.com"),
        dict(tdc("10000000044444", "1000000004", "-", "2000.00", "2000.00", "CASTIGADA", "CCAS"), NAME1="CLIENTE PRUEBA CUATRO"),
        tdc("10000000055555", "1000000005", "CLIENTE PRUEBA MALO", "abc", "10.00", "45", "VEN4"),
    ])

    def con(credito, nombre, adeudo, vencido, tipo_cred, cartera, estatus, tramo, dias, tel="", cp="06600", cosecha="", correo1="", correo2="", ree="-"):
        return {
            "CREDITO": credito, "CRÉDITO CYBER": f"9{credito[1:]}-CRN-{credito}", "NOMBRE": nombre, "RFC": "XAXX010101000",
            "TIPO DE CRÉDITO": tipo_cred, "CARTERA": cartera, f"CAPITAL AL {F}": "1000.00",
            f"ADEUDO TOTAL AL {F}": adeudo, f"MONTO VENCIDO AL {F}": vencido,
            "MONTO A 1 PAGO LIQUIDACION": "900.00", "MONTO A PAGO LIQUIDACION PLAZOS": "1200.00",
            "MONTO A 1 PAGO LIQUIDACION DICIEMBRE": "800.00", "MONTO A 1 PAGO LIQUIDACION ENERO": "810.00",
            "MONTO A 1 PAGO LIQUIDACION FEBRERO": "",
            f"DIAS MORA AL {F}": dias, f"ESTATUS AL {F}": estatus, f"TRAMO AL {F}": tramo,
            "TEL_CERT": tel, "CALLE": "CALLE FICTICIA 2", "COL": "Colonia Prueba", "CIUDAD": "Ciudad Prueba",
            "ESTADO": "CDMX", "CP": cp, "COSECHAS": cosecha, "CORREO1": correo1, "CORREO2": correo2,
            "ENFOQUE_REESTRUCTURA": ree,
        }

    c4 = con("20000004", "CLIENTE PRUEBA C4", "$1,234.50", " -   ", "Adelanto de Nómina", "Anticipo Nómina", "VIGENTE", "1-29", "10", cp="6600")
    escribir(destino / "asig" / "BASE MAESTRA_CONSUMO 31-10-2026 - SERTEC.csv", con_h, [
        con("20000001", "CLIENTE PRUEBA C1", "5000.00", "800.00", "PERSONAL", "PERSONAL", "VENCIDA", "90+", "96", tel="5577777777",
            correo1="sin-arroba", correo2="uno@correo.com", ree="aplica restructura"),
        con("20000003", "CLIENTE PRUEBA C3", "3000.00", "300.00", "PERSONAL", "PERSONAL", "VENCIDA", "90+", "96", tel="5533333333"),
        c4,
        con("20000005", "CLIENTE PRUEBA C5", "0", "0", "AUTO", "AUTO", "CASTIGADA", "CASTIGADA", "400"),
        con("20000008", "CLIENTE PRUEBA EXCLUIDO", "700.00", "70.00", "PERSONAL", "PERSONAL", "VENCIDA", "90+", "96"),
        con("20000009", "CLIENTE PRUEBA REASIGNADO", "900.00", "90.00", "Nómina revolvente", "Nómina", "VENCIDA", "60-89", "70",
            correo1="Malo@Correo.com", correo2="notiene@hotmail.com"),
    ])

    # asig_atrasada/: base de Consumo que llegó el 09/12 y se corre después (paso de asignación del job, dic-2026)
    escribir(destino / "asig_atrasada" / "BASE MAESTRA_CONSUMO 09-12-2026 - SERTEC.csv", con_h, [
        con("20000001", "CLIENTE PRUEBA C1", "5100.00", "810.00", "PERSONAL", "PERSONAL", "VENCIDA", "90+", "96", tel="5577777777"),
        con("20000003", "CLIENTE PRUEBA C3", "3100.00", "310.00", "PERSONAL", "PERSONAL", "VENCIDA", "90+", "96", tel="5533333333"),
    ])

    # Validación de la entrada (decisión 17/11)
    # asig_layout/: el banco le cambió el nombre a la columna de SALDO2 en TDC -> la asignación se detiene
    tdc_ren = [("MONTO LIQUIDACION A PLAZOS" if h == "MONTO A CUBRIR PLAZOS PAGO LIQUIDACION" else h) for h in tdc_h]
    fila_ren = dict(tdc("10000000066666", "1000000006", "CLIENTE PRUEBA SEIS", "900.00", "900.00", "45", "VEN4"))
    fila_ren["MONTO LIQUIDACION A PLAZOS"] = "4500.00"
    escribir(destino / "asig_layout" / "BASE MAESTRA_TARJETA 31-10-2026 - SERTEC.csv", tdc_ren, [fila_ren])
    escribir(destino / "asig_layout" / "BASE MAESTRA_CONSUMO 31-10-2026 - SERTEC.csv", con_h, [
        con("20000021", "CLIENTE PRUEBA C21", "5000.00", "800.00", "PERSONAL", "PERSONAL", "VENCIDA", "90+", "96"),
    ])
    # asig_datos/: layout bien, datos mal: teléfono con letras, saldo enorme (una cuenta en la columna de saldo),
    # estatus nuevo que no está en el catálogo, correo sin forma de correo. Además, el layout real de TDC:
    # VEN2 con tramo '30-59' y el saldo actualizado vacío (no se rechaza: toma el saldo PRIME)
    escribir(destino / "asig_datos" / "BASE MAESTRA_TARJETA 31-10-2026 - SERTEC.csv", tdc_h, [
        tdc("10000000077777", "1000000007", "CLIENTE PRUEBA SIETE", "900.00", "900.00", "45", "VEN4", tel="5512345678"),
        tdc("10000000088888", "1000000008", "CLIENTE PRUEBA OCHO", "900.00", "1000000008", "45", "VEN4", tel="SIN TELEFONO"),
        tdc("10000000099999", "1000000009", "CLIENTE PRUEBA NUEVE", "", "650.00", "30-59", "VEN2", tel="5512345679"),
    ])
    escribir(destino / "asig_datos" / "BASE MAESTRA_CONSUMO 31-10-2026 - SERTEC.csv", con_h, [
        con("20000031", "CLIENTE PRUEBA C31", "5000.00", "800.00", "PERSONAL", "PERSONAL", "EN REVISION", "90+", "96"),
        con("20000032", "CLIENTE PRUEBA C32", "3000.00", "300.00", "PERSONAL", "PERSONAL", "VENCIDA", "90+", "96",
            correo2="correo invalido"),
        con("20000033", "CLIENTE PRUEBA C33", "3000.00", "300.00", "PERSONAL", "PERSONAL", "VENCIDA", "90+", "96"),
    ])

    escribir(destino / "act_ok" / "SERTEC_Saldos_tdc.txt",
             ["ACCT_NUM", "CYBER", "ACC_NUM", "SALDO", "ESTATUS", "PAGO-MIN", "FECHA_CORTE", "DESPACHO"], [
        {"ACCT_NUM": "4000000000011111", "CYBER": "10000000011111", "ACC_NUM": "1000000001", "SALDO": "500.00",
         "ESTATUS": "NORM", "PAGO-MIN": "50.00", "FECHA_CORTE": "2026-10-25 00:00:00.0", "DESPACHO": "SERTEC"},
        {"ACCT_NUM": "4000000000033333", "CYBER": "10000000033333", "ACC_NUM": "1000000003", "SALDO": "900.50",
         "ESTATUS": "VEN4", "PAGO-MIN": "90.10", "FECHA_CORTE": "-", "DESPACHO": "SERTEC"},
        {"ACCT_NUM": "4000000000099999", "CYBER": "19999999999999", "ACC_NUM": "1999999999", "SALDO": "10.00",
         "ESTATUS": "VEN4", "PAGO-MIN": "1.00", "FECHA_CORTE": "-", "DESPACHO": "SERTEC"},
    ])
    cons_h = ["", "CREDITO", "CYBER", "MONTO_VENCIDO", "SALDO_DEUDOR", "FECHA-PAGO", "PROX_AMOR_A_VEN", "PAGO-MIN",
              "DIAS_MORA", "TRAMO", "DESPACHO", "FECHA"]

    def sc(i, credito, vencido, deudor, pagmin, dias, tramo):
        return {"": str(i), "CREDITO": credito, "CYBER": f"9{credito[1:]}-CRN-{credito}", "MONTO_VENCIDO": vencido,
                "SALDO_DEUDOR": deudor, "FECHA-PAGO": "20261030", "PROX_AMOR_A_VEN": "", "PAGO-MIN": pagmin,
                "DIAS_MORA": dias, "TRAMO": tramo, "DESPACHO": "SERTEC", "FECHA": "20261102"}
    escribir(destino / "act_ok" / "SERTEC_Saldos_Cons.txt", cons_h, [
        sc(1, "20000001", " 2,000.00 ", " 12,345.67 ", "700.5", "120", "90+"),
        sc(2, "20000003", " 300.00 ", " 5,000.00 ", "100", "96", "0"),
        sc(3, "20000004", " -   ", " -   ", "0", "0", "30-59"),
    ])
    pagos_h = ["CREDITO", "IMPORTE", "FECHA", "TRX", "EMPRESA", "DESPACHO"]
    escribir(destino / "act_ok" / "SERTEC_Pagos.txt", pagos_h, [
        {"CREDITO": "20000001", "IMPORTE": "$1,000.00", "FECHA": "2026-11-02", "TRX": "RECUPERACION", "EMPRESA": "CONSUMO", "DESPACHO": "SERTEC"},
        {"CREDITO": "20000004", "IMPORTE": "500.00", "FECHA": "2026-11-02", "TRX": "RECUPERACION", "EMPRESA": "CONSUMO", "DESPACHO": "SERTEC"},
        {"CREDITO": "20000004", "IMPORTE": "500.00", "FECHA": "2026-11-02", "TRX": "RECUPERACION", "EMPRESA": "CONSUMO", "DESPACHO": "SERTEC"},
        {"CREDITO": "29999999", "IMPORTE": "10.00", "FECHA": "2026-11-02", "TRX": "RECUPERACION", "EMPRESA": "CONSUMO", "DESPACHO": "SERTEC"},
    ])
    # act_layout/: el banco le cambió el nombre a SALDO en los saldos de TDC -> la actualización se detiene
    escribir(destino / "act_layout" / "SERTEC_Saldos_tdc.txt",
             ["ACCT_NUM", "CYBER", "ACC_NUM", "SALDO_ACTUAL", "ESTATUS", "PAGO-MIN", "FECHA_CORTE", "DESPACHO"], [
        {"ACCT_NUM": "4000000000011111", "CYBER": "10000000011111", "ACC_NUM": "1000000001", "SALDO_ACTUAL": "500.00",
         "ESTATUS": "NORM", "PAGO-MIN": "50.00", "FECHA_CORTE": "2026-10-25 00:00:00.0", "DESPACHO": "SERTEC"},
    ])
    escribir(destino / "act_neg" / "SERTEC_Pagos.txt", pagos_h, [
        {"CREDITO": "20000001", "IMPORTE": "-100.00", "FECHA": "2026-11-02", "TRX": "AJUSTE", "EMPRESA": "CONSUMO", "DESPACHO": "SERTEC"},
    ])
    # Etiquetas TOP que comparte Operación: folio + etiqueta
    escribir(destino / "etiquetas" / "TOP.csv", ["FOLIO", "ETIQUETA"], [
        {"FOLIO": "100003", "ETIQUETA": "REE"},
        {"FOLIO": "486-100001", "ETIQUETA": "REE"},
        {"FOLIO": "999999", "ETIQUETA": "REE"},
        {"FOLIO": "100004", "ETIQUETA": ""},
        {"FOLIO": "100003", "ETIQUETA": "REE"},
    ])
    # Etiquetado de un campo del DAT (ops.sp_etiquetar_campo): FOLIO,ETIQUETA
    escribir(destino / "etiquetas" / "ETIQUETA_SALDO1.csv", ["FOLIO", "ETIQUETA"], [
        {"FOLIO": "0102", "ETIQUETA": "$1,500.00"},          # folio con ceros -> 486-102
        {"FOLIO": "999999", "ETIQUETA": "10"},                # no está en el DAT
        {"FOLIO": "486-100001", "ETIQUETA": "abc"},           # importe inválido
        {"FOLIO": "486-100002", "ETIQUETA": ""},              # sin etiqueta
    ])
    # Nombre de Operación (MORA -> ETIQUETA1); '-' deja el campo en blanco
    escribir(destino / "etiquetas" / "ETIQUETA_MORA.csv", ["FOLIO", "ETIQUETA"], [
        {"FOLIO": "486-100001", "ETIQUETA": "MORA 2"},
        {"FOLIO": "102", "ETIQUETA": "-"},
        {"FOLIO": "", "ETIQUETA": "MORA 1"},
        {"FOLIO": "100002", "ETIQUETA": "MORA 1"},
        {"FOLIO": "486-100002", "ETIQUETA": "MORA 3"},        # repetido
    ])
    # Base externa para cruces (ops.sp_cargar_cruce_486): encabezado repetido, vacío, FILA y un valor con coma
    escribir(destino / "cruce" / "486.csv", ["CREDITO", "NOMBRE", "SALDO", "NOMBRE", "", "FILA"], [
        {"CREDITO": "1000000001", "NOMBRE": "PEREZ, JUAN", "SALDO": "1500.50", "FILA": "x"},
        {"CREDITO": "20000001", "NOMBRE": "LOPEZ", "SALDO": "20"},
        {"CREDITO": "99999999", "NOMBRE": "NO ESTA", "SALDO": "1"},
    ])
    # DAT de Fox con riesgo y folio (sql/instalacion/15_alinear_folios_fox.sql)
    (destino / "cruce" / "fox_folios.csv").write_bytes(b"RIESGO,FOLIO\n1000000003,100003\n1000000004,100004\n20000004,100001\n")
    # Segunda base (reemplaza a la primera), con fin de línea de Windows
    (destino / "cruce" / "486_b.csv").write_bytes(b"CUENTA,TRAMO\r\n1000000001,60-89\r\n")
    # Lista negra (blacklist_486.prg)
    escribir(destino / "exclusiones" / "BLACKLIST.csv", ["TEL"], [{"TEL": "55 1234 5678"}, {"TEL": "5512345678"}, {"TEL": ""},
        {"TEL": "52 55 1234 5678"}, {"TEL": "12345"}])   # solo 10 dígitos; los otros dos se rechazan
    escribir(destino / "exclusiones" / "BLACKLIST_STATUS.csv", ["TELEFONO", "OS", "FECHA", "STATUS"], [
        {"TELEFONO": "5512345678", "OS": "OS-50", "FECHA": "20261101", "STATUS": ""},       # estatus vacío: deja de excluirse
        {"TELEFONO": "5598765432", "OS": "OS-51", "FECHA": "20261101", "STATUS": "X"}])
    # Migración: CSV como los deja COPY TO … TYPE CSV de FoxPro (EXPORTAR_MIGRACION.prg):
    # encabezado en minúsculas, texto entre comillas sin espacios al final, fechas AAAA/MM/DD (SET DATE YMD, SET CENTURY ON).
    mig = destino / "migracion"
    vfp(mig / "DAT.csv", ["folio", "cliente", "sub_cte", "nombre1", "cuenta", "cuenta2", "segmento2", "riesgo", "fe_asig", "sdo_act", "etiqueta1", "etiqueta6"], [
        ["       100", "486", "NVA", "CLIENTE UNO", "20000001", "486-100", "CONSUMO", "20000001", dt.date(2026, 10, 1), 1500.50, "MORA 1", ""],
        ["       101", "486", "REA", "CLIENTE DOS", "20000002", "486-101", "TDC", "20000002", dt.date(2026, 10, 2), 0, "", "REE"],
    ])
    # Llave mala: CUENTA repetida, TDC sin riesgo y riesgo repetido -> la migración no carga nada (50913)
    vfp(destino / "migracion_llave" / "DAT.csv", ["folio", "cliente", "sub_cte", "cuenta", "cuenta2", "segmento2", "riesgo"], [
        ["       200", "486", "NVA", "30000001", "486-200", "TDC", "R-DUP"],
        ["       201", "486", "NVA", "30000002", "486-201", "TDC", "R-DUP"],
        ["       202", "486", "NVA", "30000003", "486-202", "TDC", ""],
        ["       203", "486", "NVA", "30000004", "486-203", "CONSUMO", "30000004"],
        ["       204", "486", "NVA", "30000004", "486-204", "CONSUMO", "30000004"],
    ])
    vfp(mig / "TAB7.csv", ["folio"], [["        95"], ["       150"]])
    # Como historia.dbf: sin SUB_CTE (la primera asignación es NVA y las siguientes REA); fe_baja solo para probar si viniera
    vfp(mig / "HISTORIA.csv", ["folio", "cuenta", "riesgo", "fe_asig", "fe_baja", "sdo_act", "tel1", "direcc1", "correo1"], [
        ["       160", "20000007", "R7", dt.date(2024, 5, 1), dt.date(2024, 9, 30), 1234.5, "5511112222", "CALLE 'LA FICTICIA', NO. 7", "uno@correo.com"],
        ["       150", "20000009", "R9B", dt.date(2023, 3, 1), None, None, None, None, None],   # reasignación (segunda asignación)
        ["        90", "20000009", "R9", dt.date(2019, 1, 1), dt.date(2019, 6, 1), None, None, None, None],
        ["       100", "20000001", "R1", dt.date(2026, 10, 1), None, None, None, None, None],   # periodo vigente: ya está en el DAT
        # TDC (cuenta armada con letras): mismo riesgo en tres periodos, uno sin riesgo que se recupera, y otra cuenta sin riesgo
        ["       120", "1234ABCD800101XYZ", "40001", dt.date(2021, 1, 1), None, None, None, None, None],
        ["       130", "1234ABCD800101XYZ", "40001", dt.date(2024, 1, 1), None, None, None, None, None],   # el más reciente: reusa folio
        ["       110", "1234ABCD800101XYZ", "", dt.date(2018, 1, 1), None, None, None, None, None],        # sin riesgo: toma 40001
        ["       140", "9999ZZZZ800101XYZ", "", dt.date(2022, 1, 1), None, None, None, None, None]])       # sin riesgo y sin de dónde tomarlo
    vfp(mig / "PAGTOT.csv", ["ide", "grupo", "cuenta", "fe_pag", "mont", "segmento", "agen", "fe_reg", "tran"], [
        ["500", "1", "20000001", "10022026", "000000001000.00", "pbank", "SERTEC", "10032026", "PAGO"],
        ["500", "1", "20000001", "10022026", "000000001000.00", "pbank", "SERTEC", "10032026", "PAGO"],
        ["500", "1", "2000000", "1C  0603", "2abc", "SERTE", "C  06032", "", ""],          # renglón corrido
    ])
    vfp(mig / "PURGA.csv", ["cuenta", "folio", "fe_baja", "motivo"], [
        ["20000009", "       150", dt.date(2024, 1, 10), "PAGO TOTAL"],
        ["20000009", "        90", dt.date(2018, 12, 1), ""]])                  # antes de la asignación: no aplica
    vfp(mig / "TOP.csv", ["cuenta2", "etiqueta"], [["486-100", "REE"], ["486-999", "REE"]])
    vfp(mig / "EXC486.csv", ["cuenta"], [["20000008"]])
    # Como BLACKLIST_486.DBF: TEL | FE_AGRE | OS | SOLICITUD, sin STATUS (todo cuenta como X)
    vfp(mig / "BLACKLIST.csv", ["tel", "fe_agre", "os", "solicitud"], [
        ["55 0000 0000", dt.date(2026, 1, 1), "OS-1", "OPERACION"], ["551234", dt.date(2026, 1, 1), "OS-9", ""],   # el de 6 dígitos se omite
        ["5511110000", dt.date(2026, 2, 1), "OS-2", ""]])
    # CSV como el del programa anterior: comillas dobles dentro de un campo (SQL Server no lo puede leer)
    mala = destino / "migracion_mala"
    mala.mkdir(parents=True, exist_ok=True)
    with open(mala / "HISTORIA.csv", "w", encoding="cp1252", newline="") as f:
        f.write('cuenta,folio,fe_asig,direcc1\r\n')
        f.write('"20000001","       100",2026/10/01,"CALLE UNO"\r\n')
        f.write('"20000002","       101",2026/10/01,"CALLE "DOS" 2"\r\n')
        f.write('"20000003","       102",2026/10/01,"CALLE TRES"\r\n')
    print("datos de prueba en", destino)


def vfp(ruta, campos, filas):
    ruta.parent.mkdir(parents=True, exist_ok=True)
    def v(x):
        if x is None or x == "":
            return ""
        if isinstance(x, dt.date):
            return x.strftime("%Y/%m/%d")
        if isinstance(x, (int, float)):
            return f"{x:.2f}" if isinstance(x, float) else str(x)
        return '"' + str(x).rstrip() + '"'
    with open(ruta, "w", encoding="cp437", newline="") as f:
        f.write(",".join(campos) + "\r\n")
        for fila in filas:
            f.write(",".join(v(x) for x in fila) + "\r\n")


if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else AQUI / "datos")
