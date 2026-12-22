# Vaalikoneen käyttöönotto (ohje koodausagentille)

Vaalikone on MCP-palvelin, joka antaa sinulle haun Suomen politiikan aineistoon: puolueiden ohjelmat, ryhmäpuheenvuorot, eduskunnan äänestykset ja vaalien ehdokkaat. Se toimii käyttäjän koneella. API-avainta tai kirjautumista ei ole.

Tee vaiheet järjestyksessä. Kerro käyttäjälle ennen vaihetta 2, että lataus on 165 Mt ja vie levyltä noin 430 Mt.

## 1. Tarkista uv

```
uv --version
```

Jos komentoa ei löydy, pyydä käyttäjältä lupa asentaa uv ja noudata ohjetta: https://docs.astral.sh/uv/getting-started/installation/

## 2. Lataa tietokanta

```
uvx --from git+https://github.com/trotor/vaalikone vaalikone-mcp --lataa
```

Komento asentaa ohjelman, lataa tietokannan ja tarkistaa sen tiivisteen. Hitaalla yhteydellä tähän menee minuutteja, joten anna komennolle pitkä aikaraja. Onnistunut ajo päättyy riviin `Tietokanta on valmis: <polku>`.

## 3. Lisää palvelin omaan agenttiisi

Aja vain se komento, joka vastaa agenttia, jossa toimit. Säilytä käyttäjän muut MCP-palvelimet ennallaan.

Claude Code:

```
claude mcp add --scope user vaalikone -- uvx --from git+https://github.com/trotor/vaalikone vaalikone-mcp
```

Codex:

```
codex mcp add vaalikone -- uvx --from git+https://github.com/trotor/vaalikone vaalikone-mcp
```

Gemini CLI:

```
gemini mcp add -s user vaalikone uvx --from git+https://github.com/trotor/vaalikone vaalikone-mcp
```

Cursor (`~/.cursor/mcp.json`) ja muut JSON-asetuksia käyttävät agentit. Lisää avain olemassa olevaan `mcpServers`-kohtaan:

```json
{
  "mcpServers": {
    "vaalikone": {
      "type": "stdio",
      "command": "uvx",
      "args": ["--from", "git+https://github.com/trotor/vaalikone", "vaalikone-mcp"]
    }
  }
}
```

## 4. Kerro käyttäjälle

- Agentti pitää käynnistää uudelleen, jotta työkalut tulevat näkyviin.
- Ensimmäinen kokeilu: "Miten eduskuntaryhmät äänestivät Nato-jäsenyydestä?" Oikea vastaus sisältää äänestyksen 1.3.2023: jaa 184, ei 7.
- Kysymyksen mukana Vaalikone ei lähetä mitään ulos, mutta agentin lukemat lähteet menevät agentin omalle kielimallille.

## Jos jokin ei toimi

- `Tietokanta puuttuu`: aja vaihe 2 uudelleen.
- Palvelin ei käynnisty ajoissa: aja vaihe 2 kerran loppuun, jolloin riippuvuudet ovat valmiina.
- Uudempi aineisto: aja vaihe 2 uudelleen ja käynnistä agentti uudelleen.

## Poistaminen

Poista palvelin agentista (esim. `claude mcp remove --scope user vaalikone`) ja datakansio: macOS `~/Library/Application Support/vaalikone`, Linux `~/.local/share/vaalikone`, Windows `%LOCALAPPDATA%\vaalikone`.
