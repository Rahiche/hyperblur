from pathlib import Path
import base64,json,sys
src=Path(__file__).resolve().parent
base=src.parent/'continuous/certificates'
data=json.loads((base/'r11-c4.json').read_text())
case=json.loads((base/'rounding.json').read_text())
hi=json.loads((base/'threshold.json').read_text())['8191']
code=(src/'levels-template.html').read_text().replace('__TABLES__',json.dumps(data['fit5'])).replace('__POS__',json.dumps([i/(2**57) for i in case['knots']])).replace('__HI__',json.dumps([i/(2**57) for i in hi['knots']])).replace('__PHOTO__',base64.b64encode(Path(sys.argv[1]).read_bytes()).decode())
(src.parent.parent/'Stored Levels.html').write_text(code)
