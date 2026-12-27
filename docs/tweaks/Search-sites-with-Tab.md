# Search sites with Tab

Searches a site straight from the command bar, like Arc. Type part of the site's name, its address or its shortcut, such as `y`, `yout` or `yt` for YouTube, and **Search YouTube** with a Tab key appears at the end of the bar. Press Tab and the bar turns YouTube red with a field of its own. Type what you're looking for and press Return to open the site's results.

- Return with nothing typed opens the site's front page.
- Delete in the empty field goes back to what you had typed.
- Escape closes the bar.

Tab does what it always did when there's no hint.

Pressing Tab dips the bar and sends a glow of the site's color outward, as in Arc. **Reduce Motion** in macOS's Accessibility settings turns that off, along with the fade when the bar opens and closes.

## AI

ChatGPT, Claude, Perplexity, Google AI Mode, Grok, Mistral, T3 Chat and Duck.ai are listed under **AI**. For these the bar says **Ask**, and Return opens a new chat with your prompt. What happens then is up to the service:

- ChatGPT, Perplexity, Google AI Mode, Mistral and T3 Chat normally answer right away. ChatGPT may only fill in the prompt when you're signed in.
- Claude and Duck.ai fill in the prompt, and you press Return once more.
- Grok asks before it sends the prompt.

Gemini, Copilot, DeepSeek, Kimi and Qwen aren't included, because they ignore a prompt in the address.

## Sites

About 80 sites are built in. **Settings → Patches → Search Sites with Tab** lists them, and you can turn each one off or change its name, shortcut, search address and color there. **Reset** puts a changed one back.

**Add Site…** adds your own. Search for anything on the site, copy the address of the results, and put `%s` in place of what you searched for:

```
https://www.youtube.com/results?search_query=%s
```

`{searchTerms}`, which Chrome uses, works too.

A shortcut typed in full always wins. Between two equally good matches, sites you added or changed come before the rest. So if several sites start with the same letter, give the one you want that letter as its shortcut. A site can have several, separated by commas: `g, gh`.

Your sites are part of the settings file that DiaTweaks exports.

Dia's own site search, a keyword from `dia://settings/searchEngines` followed by Space, still works as before.

Turn it on in **Settings → Patches**, or with `diatweaks enable siteSearch`.

The idea of a site search tweak for Dia and its first version are [Devsavery's](https://github.com/JaceThings/DiaTweaks/discussions/650).
