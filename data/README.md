# Star data

Real stars within 100 light years of the Sun: 9,219 stars with the Sun, 792 brown dwarfs or borderline objects, and 542 known planets. Downloaded on 29 December 2026.

## The files and their licences

**This data is not under the MIT licence of the code.** Each file has the terms of its source.

| File | Rows | From | Terms |
|---|---|---|---|
| `stars.csv` | 9,286 | Gaia (ESA), with published values from the NASA Exoplanet Archive, and estimates worked out from Gaia's measurements | [CC BY-NC 3.0 IGO](https://creativecommons.org/licenses/by-nc/3.0/igo/): credit ESA, no commercial use |
| `names.csv` | 9,974 | SIMBAD (CDS, Strasbourg): names, spectral types, and objects that Gaia's list lacks | [ODbL 1.0](https://opendatacommons.org/licenses/odbl/1-0/): credit SIMBAD, share changed versions of this file under the same licence |
| `planets.csv` | 542 | NASA Exoplanet Archive, and estimates that use `stars.csv` | NASA asks for credit. The estimates follow the terms of `stars.csv` |

For commercial use of the Gaia data, ask ESA first: data.licences@esa.int ([ESA's terms](https://www.cosmos.esa.int/web/esdc/terms-and-conditions)).

### Why two star files?

SIMBAD's licence does not allow extra limits on its data. ESA's licence adds one: no commercial use. One merged table would have to follow both, and it can't. So the files stay apart, and the app joins them in memory. **Do not commit a merged table.**

This is a careful reading of the licences by the authors, not legal advice.

## Credits

Show these in the app and keep them with every copy.

- Credit: ESA, Gaia DPAC. This work has made use of data from the European Space Agency (ESA) mission Gaia (https://www.cosmos.esa.int/gaia), processed by the Gaia Data Processing and Analysis Consortium (DPAC, https://www.cosmos.esa.int/web/gaia/dpac/consortium).
- Gaia Collaboration, Smart et al. 2021, "Gaia Early Data Release 3: The Gaia Catalogue of Nearby Stars", through the GAVO Data Center.
- This research has made use of the SIMBAD database, operated at CDS, Strasbourg, France (Wenger et al. 2000, A&AS 143, 9). SIMBAD data is available under the Open Database License.
- This research has made use of the NASA Exoplanet Archive, which is operated by the California Institute of Technology, under contract with the National Aeronautics and Space Administration under the Exoplanet Exploration Program.
- Typical star properties for the estimates: Pecaut and Mamajek 2013, ApJS 208, 9, with E. Mamajek's table of 16 April 2022. Masses of small stars: Mann et al. 2019.

## How the app joins the files

`star_id` links all three files. It is text, never a number.

1. Start with each row of `stars.csv`. Look up the same `star_id` in `names.csv`.
2. Take `name`, `other_names` and `spectral_type` from `names.csv`. With no name there, use `star_id`.
3. When `names.csv` has a `type` for that star, take **all** of these from `names.csv`, the empty ones too: `type`, `temperature_K`, `temperature_source`, `radius_sun`, `radius_source`, `mass_sun`, `mass_source`, `light_output_sun`, `map_colour`. SIMBAD knew the star better there.
4. When `radial_velocity_km_s` is empty in `stars.csv`, take it from `names.csv`.
5. When both have `notes`, show both, with "; " between them.
6. Ignore `spectral_type_estimate` when `spectral_type` is known.
7. Rows of `names.csv` that are not in `stars.csv` are complete objects of their own. There are 725.
8. `objects_in_system` is the number of rows with the same `system`.
9. When a planet has no `energy_earth`, but its `orbit_au` and the star's `light_output_sun` are known, it is `light_output_sun` divided by `orbit_au` squared. Call it an estimate.

The result has 10,011 objects. `tools/split-by-source.py` checks these rules against the full table: 0 values differ.

## Columns

| Column | Meaning |
|---|---|
| `type` | red dwarf, orange dwarf, yellow star, yellow-white star, white star, blue-white star, giant or subgiant, white dwarf, brown dwarf or borderline, unknown |
| `distance_ly`, `distance_error_ly` | distance from the Sun and its uncertainty, in light years |
| `galactic_x_ly`, `galactic_y_ly`, `galactic_z_ly` | position with the Sun at 0, 0, 0. x points to the centre of the Milky Way, z up from its disc |
| `x_ly`, `y_ly`, `z_ly` | the same position in Earth's equatorial axes. z points to the celestial north pole |
| `map_colour` | approximate real colour of the star's light |
| `temperature_K`, `radius_sun`, `mass_sun` | temperature, size and mass (Sun = 1) |
| `*_source` | `published`, or `estimate` and how it was made |
| `light_output_sun` | total light (Sun = 1), worked out |
| `age_gyr`, `age_source` | age in billions of years: `published`, or `Gaia, rough`. Unknown for most |
| `system` | objects with the same number belong together |
| `planets`, `small_mild_planets` | known planets, and those under 2 Earth masses that get 0.2 to 1.8 times Earth's energy |
| `mass_kind` | `measured`, `at least` or `estimate from size` |

An empty cell means "not known".

## How good are the estimates?

Tested on about 310 stars with published values, with those values hidden.

| Type | Temperature | Size | Mass |
|---|---|---|---|
| Red dwarfs | 1.8% | 2.5% | 1.9% |
| Orange dwarfs | 1.0% | 2.6% | 3.4% |
| Yellow to white stars | 1.1% | 3.0% | 3.1% |

This is the typical error. Close pairs that look like one star can seem too large and too heavy: see `notes`.

## What is missing

- About 10,800 stars should exist in this sphere. Most of the missing ones are close companions of a brighter star.
- Brown dwarfs are hard to see. The list gets thinner with distance: 232 within 50 light years, but only 792 within 100.
- 3 planets have no star in the tables.

## Making the files again

`tools/build-star-table.py` builds the full table from the raw downloads, and `tools/split-by-source.py` splits it by source. The raw downloads are not in this repository.
