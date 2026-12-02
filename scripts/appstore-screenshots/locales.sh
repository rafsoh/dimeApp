# App Store locales with screenshots, and the app language, region and currency each is captured in.
# es-MX and fr-CA reuse the es-ES and fr-FR screenshots (see generate.sh).
ALL_LOCALES=(en-GB en-US en-AU en-CA de-DE es-ES fr-FR it ja ko nl-NL pt-BR pt-PT ru tr zh-Hans zh-Hant uk bn-BD gu-IN hi id kn-IN ml-IN mr-IN ms or-IN pa-IN ta-IN te-IN th ur-PK vi ar-SA ca cs da el fi he hr hu no pl ro sk sl-SI sv)

locale_settings() {
  case "$1" in
    en-GB) echo "en en_GB GBP" ;;
    en-US) echo "en en_US USD" ;;
    en-AU) echo "en en_AU AUD" ;;
    en-CA) echo "en en_CA CAD" ;;
    de-DE) echo "de de_DE EUR" ;;
    es-ES) echo "es es_ES EUR" ;;
    fr-FR) echo "fr fr_FR EUR" ;;
    it) echo "it it_IT EUR" ;;
    ja) echo "ja ja_JP JPY" ;;
    ko) echo "ko ko_KR KRW" ;;
    nl-NL) echo "nl nl_NL EUR" ;;
    pt-BR) echo "pt-BR pt_BR BRL" ;;
    ru) echo "ru ru_RU RUB" ;;
    tr) echo "tr tr_TR TRY" ;;
    zh-Hans) echo "zh-Hans zh_CN CNY" ;;
    zh-Hant) echo "zh-Hant zh_TW TWD" ;;
    uk) echo "uk uk_UA UAH" ;;
    bn-BD) echo "bn bn_BD BDT" ;;
    gu-IN) echo "gu gu_IN INR" ;;
    hi) echo "hi hi_IN INR" ;;
    id) echo "id id_ID IDR" ;;
    kn-IN) echo "kn kn_IN INR" ;;
    ml-IN) echo "ml ml_IN INR" ;;
    mr-IN) echo "mr mr_IN INR" ;;
    ms) echo "ms ms_MY MYR" ;;
    or-IN) echo "or or_IN INR" ;;
    pa-IN) echo "pa pa_IN INR" ;;
    ta-IN) echo "ta ta_IN INR" ;;
    te-IN) echo "te te_IN INR" ;;
    th) echo "th th_TH THB" ;;
    ur-PK) echo "ur ur_PK PKR" ;;
    vi) echo "vi vi_VN VND" ;;
    ar-SA) echo "ar ar_SA SAR" ;;
    ca) echo "ca ca_ES EUR" ;;
    cs) echo "cs cs_CZ CZK" ;;
    da) echo "da da_DK DKK" ;;
    el) echo "el el_GR EUR" ;;
    fi) echo "fi fi_FI EUR" ;;
    he) echo "he he_IL ILS" ;;
    hr) echo "hr hr_HR EUR" ;;
    hu) echo "hu hu_HU HUF" ;;
    no) echo "nb nb_NO NOK" ;;
    pl) echo "pl pl_PL PLN" ;;
    pt-PT) echo "pt-PT pt_PT EUR" ;;
    ro) echo "ro ro_RO RON" ;;
    sk) echo "sk sk_SK EUR" ;;
    sl-SI) echo "sl sl_SI EUR" ;;
    sv) echo "sv sv_SE SEK" ;;
    *) echo "Unknown locale: $1" >&2; return 1 ;;
  esac
}
