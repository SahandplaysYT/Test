name: Build iOS Dylib (Theos)

on:
  push:
    branches: ["main", "master"]
  workflow_dispatch:

jobs:
  build:
    runs-on: ubuntu-latest

    steps:
      - name: Checkout repository
        uses: actions/checkout@v4

      - name: Setup Theos
        uses: Randomblock1/theos-action@v1
        with:
          theos-dir: ${{ github.workspace }}/theos
          theos-sdks: https://github.com/theos/sdks
          theos-sdks-branch: master

      - name: Build Dylib with Theos
        run: make FINALPACKAGE=1

      - name: Upload Dylib Artifact
        uses: actions/upload-artifact@v4
        with:
          name: UI-dylib
          path: |
            **/UI.dylib
            .theos/obj/**/UI.dylib
