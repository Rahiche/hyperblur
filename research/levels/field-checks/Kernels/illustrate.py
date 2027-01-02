"""Build a self-contained, offline demonstration from the certificate tables."""
from pathlib import Path
import csv,json
p=Path(__file__).resolve().parent
def table(name):
 with (p/name).open() as f:return [list(map(int,row)) for row in csv.reader(f)]
source=(p/'illustration.in').read_text()
(p.parent/'Witnesses.html').write_text(source.replace('BINARY_DATA',json.dumps(table('binary.csv'))).replace('BANK_DATA',json.dumps(table('bank.csv'))))
