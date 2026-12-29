"""Compose the final Mac App Store set on the sunset mesh: 2880 x 1800 RGB PNGs, no alpha."""
import sys, os
sys.path.insert(0, os.path.dirname(__file__))
from compose import compose, compose_with_popover
P='/mnt/project-files/mac-app/app-store'; R=f'{P}/raw'; F=f'{P}/final'; WALL=f'{P}/wallpaper-final.png'
os.makedirs(F, exist_ok=True)
plan=[('01-log','01-log-light'),('03-insights','02-insights-light'),('04-plan','03-plan-light'),
      ('05-new-transaction','06-editor-light'),('06-accounts','05-accounts-light'),
      ('07-log-dark','07-log-dark'),('08-insights-dark','08-insights-dark'),('09-plan-dark','09-plan-dark')]
for out,src in plan:
    if os.path.exists(f'{R}/{src}.png'): compose(WALL,f'{R}/{src}.png',f'{F}/{out}.png'); print(out)
if os.path.exists(f'{R}/10-quick-add-light.png'):
    compose_with_popover(WALL,f'{R}/01-log-light.png',f'{R}/10-quick-add-light.png',f'{F}/02-quick-add.png'); print('02-quick-add')
