#!/usr/bin/env python3
"""Converts Material Symbols (Rounded, weight 500) to Android vector drawables for the account icons.

Account icons are SF Symbols on iOS, stored by name in backups. SF Symbols can't ship on Android, so each one
draws as its closest Material Symbol (Apache 2.0, https://github.com/google/material-design-icons).
Usage:
    npm pack @material-symbols/svg-500 && tar xzf material-symbols-svg-500-*.tgz
    material2vector.py package/rounded <android res/drawable dir>
"""
import os
import re
import sys

# iOS AccountIcons.all, in its order, then the filled wallet for menus and Settings.
ICONS = {
    "wallet.bifold": "wallet", "creditcard": "credit_card", "banknote": "payments",
    "building.columns": "account_balance", "giftcard": "redeem", "iphone": "mobile",
    "lock": "lock", "umbrella": "umbrella", "chart.line.uptrend.xyaxis": "monitoring",
    "chart.pie": "pie_chart", "archivebox": "archive", "star": "star",
    "house": "home", "car": "directions_car", "airplane": "flight",
    "globe": "globe", "briefcase": "work", "building.2": "apartment",
    "person.2": "group", "person": "person", "heart": "favorite",
    "gift": "featured_seasonal_and_gifts", "graduationcap": "school", "pawprint": "pets",
    "wallet.bifold.fill": "wallet-fill",
}


def drawable(symbol):
    return "ic_account_" + re.sub(r"[^a-z0-9]+", "_", symbol)


def main(source, out):
    for symbol, material in ICONS.items():
        svg = open(os.path.join(source, material + ".svg")).read()
        paths = re.findall(r'<path d="([^"]+)"', svg)
        body = "\n".join(f'        <path android:fillColor="#FF000000" android:pathData="{d}" />' for d in paths)
        with open(os.path.join(out, drawable(symbol) + ".xml"), "w") as f:
            f.write(f'''<?xml version="1.0" encoding="utf-8"?>
<!-- SF Symbol "{symbol}", drawn as the Material Symbol "{material}" (Rounded, 500; Apache 2.0). -->
<vector xmlns:android="http://schemas.android.com/apk/res/android"
    android:width="24dp" android:height="24dp"
    android:viewportWidth="960" android:viewportHeight="960">
    <group android:translateY="960">
{body}
    </group>
</vector>
''')


if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2])
