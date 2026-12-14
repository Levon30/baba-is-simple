# Baba is Simple
This mod is designed to simplify a few of the lua functions used in the base game.
Specifically, this

## Installation
Download the Lua and lib folder and drop them in your levelpack folder (in Data/Worlds/<world-name>).
If there's already a `!init.lua`, just prepend the lines in this repo to the existing lua file. This should never conflict with other mods.

## Usage
The rules.lua completely overhauls the existing `code()` function and a few others. The main goal was to improve overall readability while also providing a robust style that allows you to modify the parser when writing your own mods.
This is not a perfect simulation of the base game `code()`! A few bugs have been fixed, firstword-reinsertion might differ as well and some limits for infinite loop/too complex have been changed.
