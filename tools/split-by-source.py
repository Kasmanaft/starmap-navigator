#!/usr/bin/env python3
"""Write the app's data files, one per licence, and check that together they give the full table.

Usage: python3 split-by-source.py <folder with the raw downloads> <output folder>
The raw downloads are not in this repository. See data/README.md. Needs numpy and pandas.

It runs build-star-table.py twice: once with everything, and once without SIMBAD's
spectral types, object types and names. A value that is the same both times comes from
Gaia or NASA and goes to stars.csv. A value that SIMBAD changes goes to names.csv.
"""
import os
import sys
import tempfile

import numpy as np
import pandas as pd

HERE = os.path.dirname(os.path.abspath(__file__))
RAW, OUT = sys.argv[1].rstrip("/"), sys.argv[2].rstrip("/")
PHYSICAL = ["type", "temperature_K", "temperature_source", "radius_sun", "radius_source", "mass_sun", "mass_source",
            "light_output_sun", "map_colour"]
PLACE = ["distance_ly", "distance_error_ly", "x_ly", "y_ly", "z_ly", "galactic_x_ly", "galactic_y_ly", "galactic_z_ly"]
OTHER = ["age_gyr", "age_source", "planets", "small_mild_planets", "system", "absolute_brightness_G", "colour_BP_RP",
         "radial_velocity_km_s", "ra_deg", "dec_deg", "motion_ra_mas_yr", "motion_dec_mas_yr"]
WITHOUT_SIMBAD = '''_go = sb.oid.isin(link.oidref); sb.loc[_go, ["sp_type", "otype"]] = ""
sb.loc[_go, "rvz_radvel"] = np.nan; sb.loc[_go, "main_id"] = "x" + sb.oid[_go]
'''


def build(folder, without_simbad):
    code = open(HERE + "/build-star-table.py", encoding="utf-8").read()
    if without_simbad:
        end = code.index("\n", code.index('link = T["sid1"]')) + 1
        code = code[:end] + WITHOUT_SIMBAD + code[end:]
    old, sys.argv = sys.argv, ["build-star-table.py", RAW, folder]
    space = {"__name__": "__main__"}
    exec(compile(code, "build-star-table.py", "exec"), space)
    sys.argv = old
    return space


def table(path):
    return pd.read_csv(path, dtype=str, keep_default_na=False).set_index("star_id")


def join(stars, names):
    """The rules that the app follows when it reads the two files."""
    out = {}
    for key, row in stars.iterrows():
        row, more = row.to_dict(), names.loc[key].to_dict() if key in names.index else {}
        row["name"] = more.get("name") or key
        row["other_names"], row["spectral_type"] = more.get("other_names", ""), more.get("spectral_type", "")
        if row["spectral_type"]:
            row["spectral_type_estimate"] = ""
        if more.get("type"):
            row.update({c: more[c] for c in PHYSICAL})
        row["radial_velocity_km_s"] = row["radial_velocity_km_s"] or more.get("radial_velocity_km_s", "")
        row["notes"] = "; ".join(p for p in (row["notes"], more.get("notes", "")) if p)
        row["in_gaia_list"] = "no" if key == "Sun" else "yes"
        out[key] = row
    for key in names.index:
        if key not in out:
            out[key] = {**names.loc[key].to_dict(), "in_gaia_list": "no"}
    joined = pd.DataFrame(out).T
    joined["objects_in_system"] = joined.groupby("system")["system"].transform("count").astype(str)
    return joined


with tempfile.TemporaryDirectory() as tmp:
    os.mkdir(tmp + "/full"), os.mkdir(tmp + "/gaia")
    space = build(tmp + "/full", False)
    build(tmp + "/gaia", True)
    full, gaia = table(tmp + "/full/nearby-stars.csv"), table(tmp + "/gaia/nearby-stars.csv")
    planets = pd.read_csv(tmp + "/full/nearby-planets.csv", dtype=str, keep_default_na=False)

listed = [k for k in full.index if full.in_gaia_list[k] == "yes"]
extra = [k for k in full.index if full.in_gaia_list[k] == "no" and k != "Sun"]

stars = gaia.loc[listed].copy()
stars["system"] = full.loc[listed].system
stars = pd.concat([full.loc[["Sun"]], stars])[PLACE + PHYSICAL + ["spectral_type_estimate"] + OTHER + ["notes"]]

names = pd.DataFrame("", index=full.index, columns=["name", "other_names", "spectral_type"] + PHYSICAL + PLACE
                     + ["spectral_type_estimate"] + OTHER + ["notes"])
for c in ("name", "other_names", "spectral_type"):
    names[c] = full[c]
names.loc[names.name == names.index, "name"] = ""
names.loc["Sun", "name"] = "Sun"
for c in PHYSICAL + PLACE + ["spectral_type_estimate"] + OTHER + ["notes"]:
    names.loc[extra, c] = full.loc[extra, c]
changed = [k for k in listed if (full.loc[k, PHYSICAL] != gaia.loc[k, PHYSICAL]).any()]
names.loc[changed, PHYSICAL] = full.loc[changed, PHYSICAL]
speed = [k for k in listed if full.radial_velocity_km_s[k] != gaia.radial_velocity_km_s[k]]
names.loc[speed, "radial_velocity_km_s"] = full.loc[speed, "radial_velocity_km_s"]
for k in listed:
    if full.notes[k] != gaia.notes[k]:
        have = gaia.notes[k].split("; ")
        names.loc[k, "notes"] = "; ".join(p for p in full.notes[k].split("; ") if p not in have)
names = names[(names != "").any(axis=1)]

host = space["n"][["pl_name", "hostname"]].drop_duplicates("pl_name").set_index("pl_name").hostname
planets.insert(1, "host_name", planets.planet.map(host))
planets.loc[planets.star_id != "", "distance_ly"] = ""
own = (planets.energy_source == "estimate") & planets.star_id.isin(set(extra) | set(changed))
planets.loc[own, ["energy_earth", "energy_source"]] = ""
planets = planets.drop(columns=["star"])

os.makedirs(OUT, exist_ok=True)
stars.to_csv(OUT + "/stars.csv", index_label="star_id")
names.to_csv(OUT + "/names.csv", index_label="star_id")
planets.to_csv(OUT + "/planets.csv", index=False)

joined = join(table(OUT + "/stars.csv"), table(OUT + "/names.csv")).loc[full.index, full.columns]
different = int((joined != full).sum().sum())
print(len(stars), "rows in stars.csv,", len(names), "in names.csv,", len(planets), "in planets.csv")
print("values that differ from the full table:", different)
sys.exit(1 if different else 0)
