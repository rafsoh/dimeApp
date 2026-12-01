package com.rafaelsoh.dime.domain

/** The colours iOS gives categories (`Color.colorArray`), as stored on them. */
val CategoryColours = listOf(
    "#279AF4", "#EC7A58", "#A6678A", "#C56AF7", "#6E7BF1", "#F3BF56", "#ED80A2", "#F6D24A",
    "#E34D63", "#61C7FA", "#7014F5", "#EB7068", "#84B4EB", "#4088AD", "#B8D6FA", "#C38D5D",
    "#A0ACF9", "#7CB0AA", "#F6D489", "#88997A", "#F1AF8A", "#2D4B7B", "#5FAF9F", "#D46D7F",
)

/** Every income category's colour on iOS. */
const val INCOME_CATEGORY_COLOUR = "#76FBB1"

/** iOS `ImportCategoryDefaults`: an emoji that suits a category's name. */
fun defaultEmoji(name: String, income: Boolean): String {
    val lowercased = name.lowercase()
    return EMOJIS.firstOrNull { (keywords, _) -> keywords.any { it in lowercased } }?.second ?: if (income) "💰" else "💸"
}

private val EMOJIS = listOf(
    listOf("grocer", "supermarket") to "🛒",
    listOf("food", "dining", "restaurant", "meal", "lunch", "dinner") to "🍜",
    listOf("coffee", "cafe") to "☕️",
    listOf("transport", "taxi", "uber", "grab", "bus", "train", "fuel", "gas", "petrol", "car", "parking") to "🚕",
    listOf("travel", "flight", "hotel", "holiday", "vacation") to "✈️",
    listOf("shop", "clothes", "clothing") to "🛍️",
    listOf("rent", "housing", "mortgage", "home") to "🏠",
    listOf("bill", "utilit", "electric", "water", "internet", "phone") to "🧾",
    listOf("subscription", "streaming") to "📺",
    listOf("fitness", "gym", "sport") to "🏋️",
    listOf("health", "medical", "doctor", "pharmacy") to "🩺",
    listOf("entertain", "movie", "game", "fun") to "🎮",
    listOf("education", "school", "book", "course") to "📚",
    listOf("gift", "donation", "charity") to "🎁",
    listOf("pet") to "🐾",
    listOf("salary", "pay", "wage") to "💼",
    listOf("invest", "dividend", "interest") to "📈",
)
