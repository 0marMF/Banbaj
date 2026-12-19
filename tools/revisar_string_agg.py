"""SQL Server 2017: STRING_AGG falla con "Argument data type nvarchar is invalid for argument 2" si el texto es VARCHAR
y el separador NVARCHAR (N'...' o variable NVARCHAR). Además el separador solo puede ser literal o variable.
Esta revisión pide que, cuando el separador es N'...' o una variable, el primer argumento sea explícitamente NVARCHAR
(CAST(... AS NVARCHAR...), CONCAT(...), N'...'). Uso: python3 tools/revisar_string_agg.py [--arreglar]"""
import re, glob, sys

def args_de(s, i):
    d, j, start, args = 1, i, i, []
    while j < len(s):
        c = s[j]
        if c == "'":
            k = j + 1
            while True:
                k = s.index("'", k)
                if k + 1 < len(s) and s[k + 1] == "'":
                    k += 2; continue
                break
            j = k + 1; continue
        if c == '(':
            d += 1
        elif c == ')':
            d -= 1
            if d == 0:
                args.append((start, j)); return args
        elif c == ',' and d == 1:
            args.append((start, j)); start = j + 1
        j += 1
    return args

OK_ARG = re.compile(r"\s*(CAST\(.*AS\s+NVARCHAR|CONCAT\(|N'|CONVERT\(\s*NVARCHAR|CASE\b.*AS\s+NVARCHAR)", re.S | re.I)
arreglar = '--arreglar' in sys.argv
malos = 0
for f in sorted(glob.glob('sql/**/*.sql', recursive=True)):
    s = open(f, encoding='utf-8').read()
    cambios = []
    for m in re.finditer(r'STRING_AGG\(', s):
        a = args_de(s, m.end())
        if len(a) < 2:
            continue
        a0 = s[a[0][0]:a[0][1]]; sep = s[a[-1][0]:a[-1][1]].strip()
        if not re.match(r"(N'|@|NCHAR)", sep, re.I):
            continue
        if re.match(r"\s*NCHAR\(", sep, re.I):
            print(f"{f}:{s[:m.start()].count(chr(10)) + 1}: separador con función (en 2017 solo literal o variable): {sep}"); malos += 1
        if OK_ARG.match(a0):
            continue
        malos += 1
        print(f"{f}:{s[:m.start()].count(chr(10)) + 1}: primer argumento sin NVARCHAR explícito: {a0.strip()[:70]}  (separador {sep})")
        cambios.append(a[0])
    if arreglar and cambios:
        for ini, fin in reversed(cambios):
            txt = s[ini:fin]
            s = s[:ini] + 'CAST(' + txt.strip() + ' AS NVARCHAR(MAX))' + s[fin:]
        open(f, 'w', encoding='utf-8').write(s)
if malos and not arreglar:
    print(f"STRING_AGG: {malos} por revisar"); sys.exit(1)
print("STRING_AGG: OK" if not malos else f"STRING_AGG: {malos} arreglados")
