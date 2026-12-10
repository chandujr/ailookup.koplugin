# AI Lookup

A KOReader plugin that explains selected text while you read. It sends the selection, along with the surrounding passage and the book's title, author, and chapter, to an AI model. The model replies with a short explanation of the text's meaning or significance, which appears in a popup.

Supported providers: OpenRouter, OpenCode, OpenCode Go, llama.cpp, and Ollama.

## Installation

Copy the `ailookup.koplugin` folder into KOReader's `plugins` directory and restart KOReader.

## Usage

1. Select a word or passage in a book.
2. Choose **AI Lookup** from the highlight menu or the dictionary popup.

## Configuration

Open the main menu and find **AI Lookup** to choose a provider, model, endpoint, and temperature.

API keys can be added in one of two ways:

- Create a plain text file in the plugin folder that contains only the key. The file name must match the provider:

  | Provider | File name |
  | --- | --- |
  | OpenRouter | `openrouter.txt` |
  | OpenCode | `opencode.txt` |
  | OpenCode Go | `opencode_go.txt` |
  | llama.cpp | `llamacpp.txt` |
  | Ollama | `ollama.txt` |

  On first start, or when you choose **Reload API keys from text files**, the plugin imports the key and deletes the file.
- Enter the key under **API Key** in the plugin's menu.

Settings are saved to `ailookup_settings.lua` in KOReader's settings folder.
