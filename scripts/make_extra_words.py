#!/usr/bin/env python3
"""Make Resources/Words/extra_words.json: Kokoro sounds for common words its own dictionaries (misaki) don't have.

    pip install cmudict wordfreq
    python3 scripts/make_extra_words.py

misaki leaves out thousands of everyday names (Kevin, Paul, Microsoft) and words (withdrew, tighter). The app then had
to guess them. This takes them from the CMU Pronouncing Dictionary (BSD licence, Carnegie Mellon University) for the
150,000 most used English words, turned into Kokoro's sound symbols, then adds the hand-written list below for
brands, tech words and foreign names. Checked against misaki on the 16,000 common words both have: 90% agree exactly,
the rest are mostly accepted variants.
"""
import json
import os
import re

import cmudict
from wordfreq import top_n_list

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
KOKORO = os.path.join(ROOT, "BundledModels", "Kokoro")
OUT = os.path.join(ROOT, "Resources", "Words", "extra_words.json")

SOUNDS = dict(AA="ɑ", AE="æ", AO="ɔ", AW="W", AY="I", B="b", CH="ʧ", D="d", DH="ð", EH="ɛ", EY="A", F="f", G="ɡ", HH="h",
              IH="ɪ", IY="i", JH="ʤ", K="k", L="l", M="m", N="n", NG="ŋ", OW="O", OY="Y", P="p", R="ɹ", S="s", SH="ʃ",
              T="t", TH="θ", UH="ʊ", UW="u", V="v", W="w", Y="j", Z="z", ZH="ʒ")
VOWELS = {"AA", "AE", "AH", "AO", "AW", "AY", "EH", "ER", "EY", "IH", "IY", "OW", "OY", "UH", "UW"}

# Written by hand, in Kokoro's symbols (A = "ay", I = "eye", O = "oh", W = "ow", Y = "oy", T = the soft American t).
BY_HAND = {
    # Apple, tech and brands
    "iphone": "ˈIfˌOn", "iphones": "ˈIfˌOnz", "ipad": "ˈIpˌæd", "ipads": "ˈIpˌædz", "ipod": "ˈIpˌɑd", "imac": "ˈImˌæk",
    "imessage": "ˈImˌɛsɪʤ", "icloud": "ˈIklˌWd", "itunes": "ˈItˌunz", "imovie": "ˈImˌuvi", "ios": "ˌIˌOˈɛs",
    "ipados": "ˌIpˌædˌOˈɛs", "macos": "mˌækˌOˈɛs", "watchos": "wˌɑʧˌOˈɛs", "tvos": "tˌivˌiˌOˈɛs", "visionos": "vˌɪʒənˌOˈɛs",
    "macbook": "mˈækbˌʊk", "airpods": "ˈɛɹpˌɑdz", "airpod": "ˈɛɹpˌɑd", "airdrop": "ˈɛɹdɹˌɑp", "airtag": "ˈɛɹtˌæɡ",
    "facetime": "fˈAstˌIm", "carplay": "kˈɑɹplˌA", "testflight": "tˈɛstflˌIt", "siri": "sˈɪɹi", "xcode": "ˈɛkskˌOd",
    "chatgpt": "ʧˌætʤˌipˌitˈi", "openai": "ˌOpᵊnˌAˈI", "anthropic": "ænθɹˈɑpɪk", "claude": "klˈɔd", "gemini": "ʤˈɛmənˌI",
    "deepmind": "dˈipmˌInd", "midjourney": "mˈɪdʤˌɜɹni", "nvidia": "ɛnvˈɪdiə", "github": "ɡˈɪthˌʌb", "gitlab": "ɡˈɪtlˌæb",
    "tiktok": "tˈɪktˌɑk", "whatsapp": "wˈʌtsˌæp", "wifi": "wˈIfˌI", "wi-fi": "wˈIfˌI", "linkedin": "lˌɪŋktˈɪn",
    "instagram": "ˈɪnstəɡɹˌæm", "snapchat": "snˈæpʧˌæt", "reddit": "ɹˈɛdɪt", "spotify": "spˈɑTəfˌI", "paypal": "pˈApˌæl",
    "ebay": "ˈibˌA", "airbnb": "ˌɛɹbˌiɛnbˈi", "uber": "ˈubəɹ", "netflix": "nˈɛtflˌɪks", "youtuber": "jˈutˌubəɹ",
    "youtubers": "jˈutˌubəɹz", "playstation": "plˈAstˌAʃən", "xbox": "ˈɛksbˌɑks", "nintendo": "nɪntˈɛndO", "sony": "sˈOni",
    "samsung": "sˈæmsˌʌŋ", "huawei": "wˈɑwˌA", "xiaomi": "ʃˈWmi", "hyundai": "hˈʌndˌA", "porsche": "pˈɔɹʃə",
    "volkswagen": "vˈOksvˌɑɡən", "ikea": "Ikˈiə", "adidas": "ədˈidəs", "nike": "nˈIki", "starbucks": "stˈɑɹbˌʌks",
    "bitcoin": "bˈɪtkˌYn", "bitcoins": "bˈɪtkˌYnz", "ethereum": "iθˈɪɹiəm", "blockchain": "blˈɑkʧˌAn", "crypto": "kɹˈɪptO",
    "javascript": "ʤˈɑvəskɹˌɪpt", "typescript": "tˈIpskɹˌɪpt", "kubernetes": "kˌubəɹnˈɛTiz", "linux": "lˈɪnəks",
    "ubuntu": "ubˈuntu", "nginx": "ˈɛnʤən ˈɛks", "mysql": "mˌIˌɛskjˌuˈɛl", "sql": "sˈikwəl", "json": "ʤˈAsən",
    "jpeg": "ʤˈApˌɛɡ", "jpegs": "ʤˈApˌɛɡz", "jpg": "ʤˈApˌɛɡ", "gif": "ɡˈɪf", "gifs": "ɡˈɪfs", "wav": "wˈæv", "ram": "ɹˈæm",
    "rom": "ɹˈɑm", "emoji": "imˈOʤi", "emojis": "imˈOʤiz", "podcast": "pˈɑdkˌæst", "podcasts": "pˈɑdkˌæsts",
    "podcaster": "pˈɑdkˌæstəɹ", "selfie": "sˈɛlfi", "selfies": "sˈɛlfiz", "hashtag": "hˈæʃtˌæɡ", "ebook": "ˈibˌʊk",
    "ebooks": "ˈibˌʊks", "app": "ˈæp", "apps": "ˈæps", "chatbot": "ʧˈætbˌɑt", "chatbots": "ʧˈætbˌɑts",
    "gigahertz": "ɡˈɪɡəhˌɜɹts", "megahertz": "mˈɛɡəhˌɜɹts", "kilohertz": "kˈɪləhˌɜɹts", "hertz": "hˈɜɹts",
    "gigabyte": "ɡˈɪɡəbˌIt", "gigabytes": "ɡˈɪɡəbˌIts", "terabyte": "tˈɛɹəbˌIt", "terabytes": "tˈɛɹəbˌIts",
    "covid": "kˈOvɪd", "vaccinate": "vˈæksənˌAt", "genai": "ʤˌɛnˌAˈI", "tesla": "tˈɛslə", "ferrari": "fəɹˈɑɹi",
    "lamborghini": "lˌæmbəɹɡˈini", "zoom": "zˈum", "kokoro": "kəkˈɔɹO", "wikipedia": "wˌɪkəpˈidiə", "imdb": "ˌIˌɛmdˌibˈi",
    # Common names and places
    "nguyen": "wˈɪn", "siobhan": "ʃəvˈɔn", "saoirse": "sˈɜɹʃə", "niamh": "nˈiv", "sean": "ʃˈɔn", "beyoncé": "biˈɑnsˌA",
    "beyonce": "biˈɑnsˌA", "zendaya": "zɛndˈAə", "xavier": "zˈAvjəɹ", "joaquin": "wɑkˈin", "jose": "hOzˈA", "josé": "hOzˈA",
    "jesus": "ʤˈizəs", "juan": "wˈɑn", "jorge": "hˈɔɹhˌA", "javier": "hˌɑviˈɛɹ", "guillermo": "ɡiˈɛɹmO", "hermione": "həɹmˈIəni",
    "chloe": "klˈOi", "chloé": "klˈOi", "zoe": "zˈOi", "zoey": "zˈOi", "phoebe": "fˈibi", "penelope": "pənˈɛləpi",
    "stephen": "stˈivən", "sinead": "ʃənˈAd", "aoife": "ˈifə", "caitlyn": "kˈAtlɪn", "kaitlyn": "kˈAtlɪn", "aaliyah": "ɑlˈiə",
    "timothée": "tˈɪməθi", "rihanna": "ɹiˈɑnə", "kanye": "kˈɑnjˌA", "shakira": "ʃəkˈɪɹə", "messi": "mˈɛsi", "ronaldo": "ɹənˈɑldO",
    "erdogan": "ˈɛɹdəwˌɑn", "erdoğan": "ˈɛɹdəwˌɑn", "ataturk": "ˈæTətˌɜɹk", "atatürk": "ˈæTətˌɜɹk", "istanbul": "ˌɪstɑnbˈul",
    "ankara": "ˈæŋkəɹə", "adana": "ˈɑdənə", "izmir": "ɪzmˈɪɹ", "antalya": "ɑntˈɑljə", "galatasaray": "ɡˌɑlətəsəɹˈI",
    "fenerbahce": "fˌɛnəɹbɑʧˈɛ", "kyiv": "kˈiv", "qatar": "kətˈɑɹ", "worcestershire": "wˈʊstəɹʃəɹ", "leicester": "lˈɛstəɹ",
    "gloucester": "ɡlˈɑstəɹ", "edinburgh": "ˈɛdənbɹə", "greenwich": "ɡɹˈɛnɪʧ", "arkansas": "ˈɑɹkənsˌɔ", "illinois": "ˌɪlənˈY",
    "versailles": "vəɹsˈI", "cannes": "kˈæn", "nietzsche": "nˈiʧə", "goethe": "ɡˈɜɹTə", "dostoevsky": "dˌɑstəjˈɛfski",
    "tchaikovsky": "ʧIkˈɔfski", "chopin": "ʃˈOpˌæn", "van gogh": "væn ɡˈO", "gogh": "ɡˈO", "hermès": "ɛɹmˈɛz", "givenchy": "ʒˌivɑnʃˈi",
    "pokemon": "pˈOkəmˌɑn", "pokémon": "pˈOkəmˌɑn", "minecraft": "mˈInkɹˌæft", "fortnite": "fˈɔɹtnˌIt", "roblox": "ɹˈOblˌɑks",
    "rowling": "ɹˈOlɪŋ", "türkiye": "tˈɜɹkijˌA", "turkiye": "tˈɜɹkijˌA", "beşiktaş": "bəʃˈɪktəʃ", "besiktas": "bəʃˈɪktəʃ",
    "fenerbahçe": "fˌɛnəɹbɑʧˈɛ", "o'neil": "Onˈil", "o'neill": "Onˈil", "o'brien": "ObɹˈIən", "o'connor": "Okˈɑnəɹ",
    "o'reilly": "OɹˈIli", "ryzen": "ɹˈIzən", "radeon": "ɹˈAdiˌɑn", "geforce": "ʤˈifˌɔɹs",
    # Food and other words with accents
    "résumé": "ɹˈɛzəmˌA", "resumé": "ɹˈɛzəmˌA", "café": "kæfˈA", "cafés": "kæfˈAz", "cliché": "kliʃˈA", "fiancé": "fˌiɑnsˈA",
    "fiancée": "fˌiɑnsˈA", "naïve": "nIˈiv", "sauté": "sɔtˈA", "purée": "pjʊɹˈA", "crème": "kɹˈɛm", "brûlée": "bɹulˈA",
    "jalapeño": "hˌɑləpˈAnjO", "jalapeños": "hˌɑləpˈAnjOz", "piñata": "pɪnjˈɑTə", "déjà": "dˌAʒˈɑ", "vu": "vˈu", "façade": "fəsˈɑd",
    "touché": "tuʃˈA", "exposé": "ˌɛkspOzˈA", "protégé": "pɹˈOTəʒˌA", "entrée": "ˈɑntɹˌA", "à": "ˈɑ", "über": "ˈubəɹ",
    "gyro": "jˈɪɹO", "pho": "fˈʌ", "quinoa": "kˈinwˌɑ", "acai": "ˌɑsɑˈi", "açaí": "ˌɑsɑˈi", "bruschetta": "bɹuskˈɛTə",
    "gnocchi": "nˈOki", "charcuterie": "ʃɑɹkˈuTəɹi", "croissant": "kɹəsˈɑnt", "croissants": "kɹəsˈɑnts", "macchiato": "mˌɑkiˈɑTO",
    "matcha": "mˈɑʧə", "sriracha": "sɪɹˈɑʧə", "baklava": "bˌɑkləvˈɑ", "kebab": "kəbˈɑb", "kebabs": "kəbˈɑbz", "tzatziki": "tsɑtsˈiki",
    # Latin and misc
    "miz": "mˈɪz", "kurush": "kəɹˈuʃ", "shouldn't've": "ʃˈʊdᵊntəv", "couldn't've": "kˈʊdᵊntəv", "wouldn't've": "wˈʊdᵊntəv",
    "hahaha": "hˌɑhɑhˈɑ", "shh": "ʃ", "hmm": "hm", "aww": "ˈɔ", "ugh": "ˈʌɡ", "yay": "jˈA",
    "should've": "ʃˈʊdəv", "could've": "kˈʊdəv", "would've": "wˈʊdəv", "might've": "mˈITəv", "must've": "mˈʌstəv", "y'all": "jˈɔl",
    "et": "ɛt", "cetera": "sˈɛTəɹə", "vs": "vˈɜɹsəs", "lol": "lˈɑl", "ok": "ˌOkˈA", "okay": "ˌOkˈA", "gonna": "ɡˈʌnə",
    "wanna": "wˈɑnə", "gotta": "ɡˈɑTə", "kinda": "kˈIndə", "gimme": "ɡˈɪmi", "dunno": "dənˈO", "yolo": "jˈOlO", "meme": "mˈim",
    "memes": "mˈimz", "fyi": "ˌɛfwˌIˈI", "asap": "ˌAsˈæp", "faq": "ˌɛfˌAkjˈu", "diy": "dˌiˌIwˈI",
}


def sounds(phones):
    """CMU's ARPAbet → Kokoro's symbols."""
    p = [(x.rstrip("012"), x[-1] if x[-1] in "012" else "") for x in phones]
    out = ""
    for i, (s, stress) in enumerate(p):
        after = p[i + 1] if i + 1 < len(p) else ("", "")
        before = p[i - 1] if i else ("", "")
        later = p[i + 2][0] if i + 2 < len(p) else ""
        mark = {"1": "ˈ", "2": "ˌ"}.get(stress, "")
        if s == "AH":
            syllabic = (after[0] in ("L", "N") and before[0] and before[0] not in VOWELS and later not in VOWELS
                        and before[0] not in ("R", "NG", "L", "W", "Y", "HH") and not (after[0] == "N" and before[0] in ("N", "M")))
            out += mark + "ʌ" if stress != "0" else ("ᵊ" if syllabic else "ə")
        elif s == "ER":
            out += mark + "ɜɹ" if stress != "0" else "əɹ"
        elif s == "T" and (before[0] in VOWELS or before[0] == "R") and after[0] in VOWELS and after[1] == "0":
            out += "t" if after[0] == "AH" and later == "N" else "T"
        else:
            out += mark + SOUNDS[s]
    return out


def main():
    with open(os.path.join(KOKORO, "us_gold.json")) as f:
        known = {w.lower() for w in json.load(f)}
    with open(os.path.join(KOKORO, "us_silver.json")) as f:
        known |= {w.lower() for w in json.load(f)}
    cmu = cmudict.dict()
    out = {}
    for word in top_n_list("en", 150_000):
        # Two letters are nearly always short forms ("st", "dr"); no vowel letter means initials ("bbc").
        if len(word) < 3 or not re.fullmatch(r"[a-z]+", word) or not re.search("[aeiouy]", word):
            continue
        if word not in known and word in cmu:
            out[word] = sounds(cmu[word][0])
    out.update({w: s for w, s in BY_HAND.items() if " " not in w})
    with open(os.path.join(KOKORO, "tokens.txt"), encoding="utf-8") as f:
        symbols = {line[0] for line in f}
    bad = {w: s for w, s in out.items() if not set(s) <= symbols}
    if bad:
        raise SystemExit(f"error: sounds Kokoro doesn't know: {bad}")
    os.makedirs(os.path.dirname(OUT), exist_ok=True)
    with open(OUT, "w", encoding="utf-8") as f:
        json.dump(out, f, ensure_ascii=False, sort_keys=True, separators=(",", ":"))
    print(f"{len(out)} words, {os.path.getsize(OUT) / 1e3:.0f} kB")


if __name__ == "__main__":
    main()
