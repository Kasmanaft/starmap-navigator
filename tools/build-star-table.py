#!/usr/bin/env python3
"""Build the full star table and planet table from the raw downloads.

Usage: python3 build-star-table.py <folder with the two source files> <output folder>
Needs Python 3 with numpy and pandas. Sources:
  starmap-star-data.json              raw tables from GAVO (Gaia Catalogue of Nearby Stars), Gaia DR3,
                                      SIMBAD and the NASA Exoplanet Archive, downloaded 29 December 2026
  EEM_dwarf_UBVIJHK_colors_Teff.txt   E. Mamajek's table of typical star properties, version 2022.04.16
Estimates: temperature from colour, size and mass from brightness. See data/README.md.
"""
import io, json, sys
import numpy as np, pandas as pd
src, out = sys.argv[1].rstrip("/"), sys.argv[2].rstrip("/")
LY, LIMIT_PLX = 3.261563777, 1000 / (100 / 3.261563777)          # light years per parsec; parallax at 100 light years
S = json.load(open(src + "/starmap-star-data.json", encoding="utf-8"))
T = {k: pd.read_csv(io.StringIO(v), dtype=str, keep_default_na=False) for k, v in S.items() if k != "retrieved"}
nums = lambda d, cs: d.assign(**{c: pd.to_numeric(d[c], errors="coerce") for c in cs})
clean = lambda s: s.str.replace(r"\s+", " ", regex=True).str.strip()

# ---- typical properties of ordinary (main-sequence) stars
L = open(src + "/EEM_dwarf_UBVIJHK_colors_Teff.txt", encoding="utf-8", errors="replace").read().split("\n")
i0 = next(i for i, l in enumerate(L) if l.startswith("SpT ") and "M_Ks" in l); hdr = L[i0].split()[:31]; rows = []
for l in L[i0 + 1:]:
    if l.startswith("#"): break
    if len(l.split()) >= 31: rows.append(l.split()[:31])
ms = pd.DataFrame(rows, columns=hdr)
for c in hdr[1:]:
    s = ms[c].str.replace(":", "", regex=False); ms[c] = pd.to_numeric(s.where(~s.str.fullmatch(r"\.+")), errors="coerce")
ms = ms[ms.SpT.str.match(r"^[BAFGKMLT]")].reset_index(drop=True)
ORDER = "BAFGKMLT"                                                 # B0 = 0, A0 = 10, F0 = 20, G0 = 30, K0 = 40, M0 = 50, L0 = 60, T0 = 70
code = lambda sp: ORDER.index(sp[0]) * 10 + float(sp[1:].rstrip("V"))
ms["code"] = ms.SpT.map(code)
def interp(x, xs, ys):
    d = pd.DataFrame({"x": xs, "y": ys}).dropna().groupby("x", as_index=False).y.mean().sort_values("x")
    return np.interp(np.asarray(x, float), d.x, d.y, left=np.nan, right=np.nan)
mc = ms[ms["Bp-Rp"].notna() & (ms["Bp-Rp"] < 4.9)]
mann19 = lambda mk: 10 ** np.polyval([-2.13e-4, 1.42e-4, 7.87e-3, -8.43e-4, -0.208, -0.642], mk - 7.5)   # Mann et al. 2019
def sp_code(sp):                                                   # "dM5.5e" -> 55.5 (first component only)
    m = pd.Series(sp).str.extract(r"^(?:k|e?s?d)?([BAFGKMLT])(\d(?:\.\d+)?)?")
    c = m[0].map(lambda q: ORDER.index(q) * 10 if isinstance(q, str) else np.nan)
    return (c + pd.to_numeric(m[1], errors="coerce")).to_numpy()

# ---- Gaia stars
g = T["gcns"]; g = nums(g, [c for c in g.columns if c not in ("source_id", "name_2mass")])
sb = nums(T["sb"], ["ra", "dec", "plx_value", "plx_err", "pmra", "pmdec", "rvz_radvel"]); sb["main_id"] = clean(sb.main_id)
ids = pd.concat([T["sid2"], T["sid3"]]); ids["id"] = clean(ids.id)
link = T["sid1"].assign(gid=T["sid1"].id.str.replace("Gaia DR3", "").str.strip())
g = g.merge(link[["gid", "oidref"]].drop_duplicates("gid"), left_on="source_id", right_on="gid", how="left") \
     .merge(sb[["oid", "main_id", "sp_type", "otype", "rvz_radvel"]], left_on="oidref", right_on="oid", how="left")
a = T["gaia"]; a = nums(a, [c for c in a.columns if c not in ("phot_variable_flag", "spectraltype_esphs")])
key = lambda d: d.ra.map("{:.5f}".format) + "_" + d.dec.map("{:.5f}".format)
g["k"], a["k"] = key(g), key(a)
g = g.merge(a[["k", "radial_velocity", "phot_variable_flag", "non_single_star", "age_flame"]].drop_duplicates("k"), on="k", how="left")
g["star_id"] = "Gaia DR3 " + g.source_id; g["in_gaia_list"] = "yes"
# ---- known objects that Gaia's nearby list misses (very bright stars, close companions, faint brown dwarfs)
q = T["miss"].copy(); q["main_id"] = clean(q.main_id); q = nums(q, ["ra", "dec", "plx_value"])
q = q[~q.main_id.isin(g.main_id)].merge(sb[["oid", "main_id", "sp_type", "plx_value", "plx_err", "pmra", "pmdec", "rvz_radvel"]], on="main_id", how="left", suffixes=("", "_now"))
def near(ra, dec, plx, t, sec):                                     # nearest entries of t on the sky, at a similar distance
    k = np.hypot((t.ra - ra) * np.cos(np.radians(dec)), t.dec - dec) * 3600; return t[(k < sec) & ((t.plx_value / plx - 1).abs() < 0.15)].assign(sep=k)
drop = []
for i, w_ in q.iterrows():
    if pd.isna(w_.plx_value_now):                                  # SIMBAD has renamed this entry
        c = near(w_.ra, w_.dec, w_.plx_value, sb[~sb.otype.isin(["Pl", "Pl?"])], 4).sort_values("sep")
        if len(c) and c.oid.isin(g.oid).any() and not (~c.oid.isin(g.oid) & ~c.oid.isin(q.oid)).any(): drop.append(i); continue
        c = c[~c.oid.isin(g.oid) & ~c.oid.isin(q.oid)]
        if len(c):
            for a_, b_ in (("oid", "oid"), ("main_id", "main_id"), ("sp_type", "sp_type"), ("plx_value_now", "plx_value"), ("plx_err", "plx_err"), ("pmra", "pmra"), ("pmdec", "pmdec"), ("rvz_radvel", "rvz_radvel")): q.at[i, a_] = c.iloc[0][b_]
    if not str(q.at[i, "sp_type"] if pd.notna(q.at[i, "sp_type"]) else "").strip():
        c = near(w_.ra, w_.dec, w_.plx_value, sb[sb.sp_type.str.strip().ne("") & ~sb.oid.isin(g.oid)], 4).sort_values("sep")
        if len(c): q.at[i, "sp_type"] = c.iloc[0].sp_type
q = q.drop(index=drop); q = q[~(q.oid.notna() & q.duplicated("oid"))]
q["parallax"] = q.plx_value_now.fillna(q.plx_value); q["parallax_error"] = q.plx_err; q = q[q.parallax > LIMIT_PLX]
q["star_id"] = "SIMBAD " + q.main_id; q["in_gaia_list"] = "no"
# ---- other real objects in SIMBAD: named stars and confirmed brown dwarfs with a solid distance, not already listed
x = sb[~sb.oid.isin(g.oid) & ~sb.oid.isin(q.oid) & (sb.plx_value > LIMIT_PLX)]
x = x[(x.otype.eq("BD*") & (x.plx_value / x.plx_err > 5)) | (x.main_id.str.match(r"^(?:\* |HD |GJ |Wolf |Ross |HIP |BD[+-]|CD-|V\* )") & ~x.otype.isin(["Pl", "Pl?", "**", "err", "BD?", "WD?", "EB*"]) & x.sp_type.str.strip().ne("") & (x.plx_value / x.plx_err > 8))].copy()
pos = pd.concat([g[["ra", "dec", "parallax"]], q[["ra", "dec", "parallax"]]]).dropna()
dup = [bool(((np.hypot((pos.ra - e.ra) * np.cos(np.radians(e.dec)), pos.dec - e.dec) * 3600 < 30) & ((pos.parallax / e.plx_value - 1).abs() < 0.15)).any()) for e in x.itertuples()]
x = x[~np.array(dup)]; base = set(x.main_id.str.replace(r" ?[AB]$", "", regex=True)[x.main_id.str.contains(r"[AB]$")]); x = x[~x.main_id.isin(base)]
x = x.rename(columns={"plx_value": "parallax", "plx_err": "parallax_error"}).assign(star_id="SIMBAD " + x.main_id, in_gaia_list="no", otype=x.otype.str.rstrip("*"))
q = pd.concat([q, x], ignore_index=True)
s = pd.concat([g, q[["star_id", "in_gaia_list", "oid", "main_id", "sp_type", "otype", "ra", "dec", "parallax", "parallax_error", "pmra", "pmdec", "rvz_radvel"]]], ignore_index=True)
sun = pd.DataFrame([{"star_id": "Sun", "main_id": "Sun", "sp_type": "G2V", "in_gaia_list": "no"}]); s["sp_type"] = s.sp_type.fillna("").str.strip()

# ---- brightness, colour, position
s["d_pc"] = 1000 / s.parallax; s["distance_ly"] = s.d_pc * LY; s["distance_error_ly"] = s.distance_ly * s.parallax_error / s.parallax
r, d = np.radians(s.ra), np.radians(s.dec)
s["x_ly"], s["y_ly"], s["z_ly"] = s.distance_ly * np.cos(d) * np.cos(r), s.distance_ly * np.cos(d) * np.sin(r), s.distance_ly * np.sin(d)
A = np.array([[-0.0548755604, -0.8734370902, -0.4838350155], [0.4941094279, -0.4448296300, 0.7469822445], [-0.8676661490, -0.1980763734, 0.4559837762]])
G3 = s[["x_ly", "y_ly", "z_ly"]].to_numpy() @ A.T; s["galactic_x_ly"], s["galactic_y_ly"], s["galactic_z_ly"] = G3.T
s["MG"] = s.phot_g_mean_mag - 5 * np.log10(s.d_pc) + 5; s["MK"] = s.k_m_2mass - 5 * np.log10(s.d_pc) + 5
s["bprp"] = s.phot_bp_mean_mag - s.phot_rp_mean_mag; s["over"] = interp(s.bprp, mc["Bp-Rp"], mc.M_G) - s.MG
s["code"] = sp_code(s.sp_type)

# ---- type
spD = s.sp_type.str.match(r"^D[ABCOQZX]"); wd = (s.wd_prob > 0.5) | (spD & ~((s.MG > 16) & (s.bprp > 2.5)))
wd |= s.main_id.fillna("").eq("EGGR 52")
lum3 = s.sp_type.str.contains(r"III|II\b", regex=True) & ~s.sp_type.str.contains(r"\+D")
giant = ~wd & (((s.MG < 4) & (s.bprp > 0.9) & (s.over > 2)) | (s.MG.isna() & lum3 & (s.code >= 30)))
faint = ~wd & (((s.MG >= 16) & ~s.sp_type.str.contains(r"^(?:e?s?d)?M", regex=True)) | (s.code >= 60) | (s.MG.isna() & s.otype.fillna("").str.startswith("BD")) | s.main_id.fillna("").str.startswith("Luhman 16"))
faint |= ~wd & s.sp_type.str.contains(r"^M1\d", regex=True); faint &= ~(s.code.between(50, 60, inclusive="left") & (s.MG < 16))
photo = np.select([s.MG < 5.5, s.MG < 8.1, s.MG >= 8.1], ["bright", "K", "M"], "")
letter = np.where(s.bprp < 0.377, "A", np.where(s.bprp < 0.784, "F", "G"))
byspec = s.code.map(lambda c: "" if np.isnan(c) else ORDER[int(c // 10)])
cls = np.where(photo == "bright", np.where(s.bprp.notna(), letter, byspec), np.where(photo == "", byspec, photo))
names = {"B": "blue-white star", "A": "white star", "F": "yellow-white star", "G": "yellow star", "K": "orange dwarf", "M": "red dwarf", "": "unknown"}
low = ~wd & ~giant & ~faint & (cls == "") & s.otype.fillna("").isin(["LM", "LM*"]); cls = np.where(low, "M", cls)
s["type"] = np.select([wd, giant, faint], ["white dwarf", "giant or subgiant", "brown dwarf or borderline"], pd.Series(cls).map(names).fillna("unknown"))
ordinary = ~(wd | giant | faint)

# ---- published values for stars with known planets
n = T["nasa"]; n = nums(n, ["sy_dist", "ra", "dec", "pl_orbper", "pl_orbsmax", "pl_rade", "pl_bmasse", "pl_insol", "pl_eqt", "disc_year", "st_teff", "st_mass", "st_rad", "st_age", "st_rotp"])
n = n[n.sy_dist * LY < 100].copy(); n["star_id"] = n.gaia_dr3_id.str.strip().where(n.gaia_dr3_id.str.fullmatch(r"\s*Gaia DR3 \d+\s*"))
n.loc[~n.star_id.isin(s.star_id), "star_id"] = np.nan
far = set(ids[ids.oidref.isin(sb.oid[sb.plx_value < LIMIT_PLX])].id); n = n[n.star_id.notna() | ~(n.hostname.isin(far) | n.hip_name.isin(far))]      # newer data put these stars beyond 100 light years
byname = {re_id: sid for re_id, sid in ids.merge(s[["oid", "star_id"]].dropna(), left_on="oidref", right_on="oid")[["id", "star_id"]].itertuples(index=False)}
for i, p in n[n.star_id.isna()].iterrows():
    hit = next((byname[c] for c in (p.hostname, clean(pd.Series([p.hip_name]))[0], clean(pd.Series([p.hd_name]))[0], p.hostname) if c in byname), None)
    if hit is None:
        sep = np.hypot((s.ra - p.ra) * np.cos(np.radians(p.dec)), s.dec - p.dec) * 3600; ok = (sep < 90) & ((s.d_pc / p.sy_dist - 1).abs() < 0.06)
        hit = s.star_id[sep[ok].idxmin()] if ok.any() else None
    n.at[i, "star_id"] = hit
host = n.dropna(subset=["star_id"]).groupby("star_id")[["st_teff", "st_mass", "st_rad", "st_age", "st_rotp"]].first()
s = s.merge(host, left_on="star_id", right_index=True, how="left")

# ---- estimates
col_ok = s.bprp.between(-0.03, 4.0) & ~(s.MG > 14)
T_chk = pd.Series(interp(s.MG, ms.M_G, ms.Teff)); col_ok &= ~((s.MG >= 8.1) & ((pd.Series(interp(s.bprp, mc["Bp-Rp"], mc.Teff)) / T_chk - 1).abs() > 0.25)); T_col = np.where(col_ok, interp(s.bprp, mc["Bp-Rp"], mc.Teff), np.nan)
T_k = pd.Series(interp(s.MK, ms.M_Ks, ms.Teff)); T_k = T_k.where(~((T_k / T_chk - 1).abs() > 0.15)); T_mag = T_k.fillna(T_chk); T_sp = interp(s.code, ms.code, ms.Teff)
wd_idx = pd.to_numeric(s.sp_type.str.extract(r"^D[A-Z]*?(\d{1,2}(?:\.\d+)?)")[0], errors="coerce")
T_est = pd.Series(np.select([wd, giant, faint], [50400 / wd_idx, T_col, pd.Series(T_sp).fillna(T_mag)], pd.Series(T_col).fillna(T_mag).fillna(pd.Series(T_sp))), index=s.index)
T_src = np.select([wd, giant, faint & ~np.isnan(T_sp), ordinary & col_ok, ordinary & T_mag.notna()], ["estimate from white dwarf class", "estimate from colour", "estimate from spectral type", "estimate from colour", "estimate from brightness"], "estimate from spectral type")
m_g, m_k = interp(s.MG, ms.M_G, ms.Msun), np.where(s.MK.between(4.5, 10.5), mann19(s.MK), np.nan); r_g, r_k = interp(s.MG, ms.M_G, ms.R_Rsun), interp(s.MK, ms.M_Ks, ms.R_Rsun)
ratio = m_k / m_g; k_ok = (s.MG >= 5.5) & (ratio > 0.75) & (ratio < 1.33)          # infrared light not mixed with a neighbour
L_G = 10 ** (-0.4 * (s.MG + interp(s.bprp, mc["Bp-Rp"], (mc.Mbol - mc.M_G)) - 4.74)); r_lt = np.sqrt(L_G) * (5772 / T_col) ** 2
m_sp, r_sp = interp(s.code, ms.code, ms.Msun), interp(s.code, ms.code, ms.R_Rsun); nomag = s.MG.isna()
evolved = (s.MG < 5.5) & (s.over > 1.5)
M_est = np.select([~ordinary | evolved, k_ok, s.MG.notna()], [np.nan, m_k, m_g], m_sp)
R_est = np.select([wd, giant | (ordinary & (s.MG < 5.5)), faint, k_ok, s.MG.notna()], [np.nan, r_lt, r_k, r_k, r_g], r_sp)
R_est = np.where(ordinary & (s.MG < 5.5) & np.isnan(R_est), r_g, R_est)
def merge(pub, est, src_txt):
    est = pd.Series(np.asarray(est, float), index=s.index); return pub.fillna(est), np.where(pub.notna(), "published", np.where(est.notna(), src_txt, ""))
s["temperature_K"], s["temperature_source"] = merge(s.st_teff, T_est, T_src); s["temperature_K"] = (s.temperature_K / 10).round() * 10
how = np.where(nomag, "estimate from spectral type", "estimate from brightness")
s["radius_sun"], s["radius_source"] = merge(s.st_rad, R_est, how); s["mass_sun"], s["mass_source"] = merge(s.st_mass, M_est, how)
lum = pd.Series(np.where((s.MG < 5.5) & ~np.isnan(L_G), L_G, s.radius_sun ** 2 * (s.temperature_K / 5772) ** 4)); s["light_output_sun"] = lum.where(~wd)
s["age_gyr"] = s.st_age.fillna(s.age_flame.where(ordinary & (s.MG < 5.5))); s["age_source"] = np.where(s.st_age.notna(), "published", np.where(s.age_gyr.notna(), "Gaia, rough", ""))
def rgb(t):                                                       # approximate colour of a glowing body
    if np.isnan(t): return ""
    x = min(max(t, 1000), 40000) / 100
    R = 255 if x <= 66 else 329.7 * (x - 60) ** -0.1332; G = 99.47 * np.log(x) - 161.12 if x <= 66 else 288.12 * (x - 60) ** -0.0755
    B = 255 if x >= 66 else (0 if x <= 19 else 138.52 * np.log(x - 10) - 305.04); return "#%02x%02x%02x" % tuple(int(min(max(v, 0), 255)) for v in (R, G, B))
s["map_colour"] = s.temperature_K.map(rgb)
est_sp = [("" if np.isnan(v) else ms.SpT[int((ms.Teff - v).abs().idxmin())]) for v in s.temperature_K.where(ordinary)]
s["spectral_type"] = s.sp_type; s["spectral_type_estimate"] = np.where(s.sp_type.eq(""), est_sp, "")

# ---- names
I = ids.groupby(["oidref"]).id.apply(list).to_dict(); greek = {"alf": "Alpha", "bet": "Beta", "gam": "Gamma", "del": "Delta", "eps": "Epsilon", "zet": "Zeta", "eta": "Eta", "tet": "Theta", "iot": "Iota", "kap": "Kappa", "lam": "Lambda", "mu.": "Mu", "nu.": "Nu", "ksi": "Xi", "omi": "Omicron", "pi.": "Pi", "rho": "Rho", "sig": "Sigma", "tau": "Tau", "ups": "Upsilon", "phi": "Phi", "chi": "Chi", "psi": "Psi", "ome": "Omega"}
def bayer(x):
    p = x[2:].split(" "); h = p[0]; k = h[:3]
    return " ".join([(greek[k] + h[3:].lstrip("0.")) if k in greek else h] + p[1:])
FAMILIAR = {"* alf Cen A": "Alpha Centauri A", "* alf Cen B": "Alpha Centauri B", "* alf CMa B": "Sirius B", "* eps Eri": "Epsilon Eridani", "* omi02 Eri": "40 Eridani A", "* omi02 Eri B": "40 Eridani B", "* omi02 Eri C": "40 Eridani C", "NAME Barnard's star": "Barnard's Star", "* tau Cet": "Tau Ceti", "* eps Ind": "Epsilon Indi", "* eps Ind A": "Epsilon Indi A"}
def pick(o, main):
    if main in FAMILIAR: return FAMILIAR[main]
    if any(x == "GJ 411" for x in I.get(o, [])): return "Lalande 21185"
    if any("van Maanen" in x for x in I.get(o, [])): return "Van Maanen's Star"
    L_ = I.get(o, []); nm = [x[5:] for x in L_ if x.startswith("NAME ")]; plain = [x for x in nm if (sum(ch.isdigit() for ch in x) <= 1 or x.split(" ")[0] in ("Lalande", "Lacaille", "Struve", "Groombridge", "Gliese", "Kruger")) and "MASS" not in x and len(x) < 28]
    if isinstance(main, str) and main.startswith("NAME "): return main[5:]
    if plain: return min(plain, key=lambda x: (x.isupper(), "Star" not in x and "star" not in x and " " in x, len(x)))
    for pre in ("* ", "Wolf ", "Ross ", "GJ ", "HD ", "HIP "):
        c = [x for x in L_ if x.startswith(pre)]
        if c: return bayer(min(c, key=lambda x: (not x[2:5] in greek, len(x)))) if pre == "* " else min(c, key=len)
    if isinstance(main, str): return bayer(main) if main.startswith("* ") else main.replace("V* ", "")
    return ""
s["name"] = [pick(o, m) for o, m in zip(s.oid, s.main_id)]
s["other_names"] = ["; ".join(dict.fromkeys([bayer(x) if x.startswith("* ") else x.replace("NAME ", "").replace("V* ", "") for x in I.get(o, [])])) for o in s.oid]

# ---- systems: stars closer together than 0.25 light years on the sky and at the same distance
U = s[["x_ly", "y_ly", "z_ly"]].to_numpy() / s.distance_ly.to_numpy()[:, None]; D = s.distance_ly.to_numpy(); E = s.distance_error_ly.fillna(s.distance_ly * 0.05).to_numpy(); par = np.arange(len(s))
def root(i):
    while par[i] != i: par[i] = par[par[i]]; i = par[i]
    return i
for i in range(len(s)):
    c = U[i + 1:] @ U[i]; near = np.where(c > np.cos(min(0.25 / D[i], 0.2)))[0] + i + 1
    for j in near:
        ang = np.linalg.norm(U[i] - U[j])
        if ang * min(D[i], D[j]) < 0.25 and abs(D[i] - D[j]) < max(0.5, 3 * np.hypot(E[i], E[j])): par[root(j)] = root(i)
s["_r"] = [root(i) for i in range(len(s))]; order = s.groupby("_r").distance_ly.min().sort_values().index; num = {r_: k + 1 for k, r_ in enumerate(order)}
s["system"] = s._r.map(num); s["objects_in_system"] = s.groupby("_r").star_id.transform("count")

# ---- planets
n["dist"] = n.star_id.map(s.set_index("star_id").distance_ly).fillna(n.sy_dist * LY)
n["energy_earth"] = n.pl_insol; lumof = s.set_index("star_id").light_output_sun; est_e = n.star_id.map(lumof) / n.pl_orbsmax ** 2
n["energy_source"] = np.where(n.pl_insol.notna(), "published", np.where(est_e.notna(), "estimate", "")); n["energy_earth"] = n.pl_insol.fillna(est_e)
n["small_and_mild"] = np.where((n.pl_bmasse < 2) & n.energy_earth.between(0.2, 1.8, inclusive="neither"), "yes", "")
P = pd.DataFrame({"planet": n.pl_name, "star": n.star_id.map(s.set_index("star_id").name).fillna(n.hostname), "star_id": n.star_id, "distance_ly": n.dist.round(2), "year_days": n.pl_orbper.round(3), "orbit_au": n.pl_orbsmax.round(4),
    "mass_earth": n.pl_bmasse.round(2), "mass_kind": n.pl_bmassprov.map({"Mass": "measured", "Msini": "at least", "M-R relationship": "estimate from size"}).fillna(n.pl_bmassprov), "radius_earth": n.pl_rade.round(2), "energy_earth": n.energy_earth.round(3), "energy_source": n.energy_source,
    "average_temperature_K": n.pl_eqt.round(), "small_and_mild": n.small_and_mild, "year_announced": n.disc_year.astype("Int64")}).sort_values(["distance_ly", "planet"])
cnt = P.groupby("star_id").planet.count(); mild = P[P.small_and_mild.eq("yes")].groupby("star_id").planet.count()
s["planets"] = s.star_id.map(cnt).fillna(0).astype(int); s["small_mild_planets"] = s.star_id.map(mild).fillna(0).astype(int)

# ---- notes and output
note = pd.Series("", index=s.index)
def add(mask, t): global note; note = note.where(~mask, note + np.where(note.eq(""), "", "; ") + t)
add(ordinary & (s.MG >= 5.5) & (s.over > 0.5) & ~s.radius_source.eq("published"), "brighter than normal for its colour, so it may be two close stars: size and mass may be too high")
add((s.ruwe > 1.4) | (s.ipd_frac_multi_peak > 10) | (s.non_single_star > 0), "possible hidden companion, because the Gaia measurement is less clean"); add(s.sp_type.str.contains(r"\+\s*D"), "has a white dwarf companion"); add(spD & s.sp_type.str.contains(r"\+"), "light mixed with a companion")
add(s.phot_variable_flag.eq("VARIABLE"), "brightness varies"); add(giant & s.MG.isna(), "size not estimated, because it is a giant"); s["notes"] = note
s["radial_velocity_km_s"] = s.adoptedrv.fillna(s.radial_velocity).fillna(s.rvz_radvel)
S0 = dict(star_id="Sun", name="Sun", other_names="", type="yellow star", spectral_type="G2V", spectral_type_estimate="", distance_ly=0, distance_error_ly=0, x_ly=0, y_ly=0, z_ly=0, galactic_x_ly=0, galactic_y_ly=0, galactic_z_ly=0, temperature_K=5770, temperature_source="published", radius_sun=1, radius_source="published", mass_sun=1, mass_source="published", light_output_sun=1, map_colour=rgb(5770), age_gyr=4.57, age_source="published", system=0, objects_in_system=1, planets=8, small_mild_planets=1, in_gaia_list="no", notes="")
s = s.rename(columns={"MG": "absolute_brightness_G", "bprp": "colour_BP_RP", "ra": "ra_deg", "dec": "dec_deg", "pmra": "motion_ra_mas_yr", "pmdec": "motion_dec_mas_yr"})
cols = ["star_id", "name", "type", "spectral_type", "spectral_type_estimate", "distance_ly", "distance_error_ly", "x_ly", "y_ly", "z_ly", "galactic_x_ly", "galactic_y_ly", "galactic_z_ly", "map_colour", "temperature_K", "temperature_source", "radius_sun", "radius_source", "mass_sun", "mass_source", "light_output_sun", "age_gyr", "age_source", "planets", "small_mild_planets", "system", "objects_in_system", "absolute_brightness_G", "colour_BP_RP", "radial_velocity_km_s", "ra_deg", "dec_deg", "motion_ra_mas_yr", "motion_dec_mas_yr", "in_gaia_list", "other_names", "notes"]
R = pd.concat([pd.DataFrame([S0]), s.sort_values("distance_ly")], ignore_index=True).reindex(columns=cols)
dec = {"distance_ly": 3, "distance_error_ly": 3, "x_ly": 3, "y_ly": 3, "z_ly": 3, "galactic_x_ly": 3, "galactic_y_ly": 3, "galactic_z_ly": 3, "radius_sun": 3, "mass_sun": 3, "age_gyr": 1, "absolute_brightness_G": 2, "colour_BP_RP": 2, "radial_velocity_km_s": 1, "ra_deg": 6, "dec_deg": 6, "motion_ra_mas_yr": 1, "motion_dec_mas_yr": 1}
R = R.round(dec); R["light_output_sun"] = R.light_output_sun.map(lambda v: "" if pd.isna(v) else "%.3g" % v); R["temperature_K"] = R.temperature_K.astype("Int64")
R.to_csv(out + "/nearby-stars.csv", index=False); P.to_csv(out + "/nearby-planets.csv", index=False)
print(len(R), "stars and other objects,", len(P), "planets")
