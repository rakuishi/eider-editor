APP := build/EiderEditor.app
INSTALLED_APP := /Applications/EiderEditor.app
# Xcode のビルド結果の置き場所（リポジトリの build/ の中にまとめる）
DERIVED := build/DerivedData
XCODEBUILD := xcodebuild -project EiderEditor.xcodeproj -scheme EiderEditor -derivedDataPath $(DERIVED)

.PHONY: build debug quit run install test clean

# リリースビルドして build/EiderEditor.app を作る（アイコンの変換と署名は Xcode が行う）
build:
	$(XCODEBUILD) -configuration Release build -quiet
	rm -rf $(APP)
	cp -R $(DERIVED)/Build/Products/Release/EiderEditor.app $(APP)
	@echo "Built $(APP)"

# デバッグビルド（デバッグ用スナップショットなどが有効）
debug:
	$(XCODEBUILD) -configuration Debug build -quiet
	@echo "Built $(DERIVED)/Build/Products/Debug/EiderEditor.app"

# 起動中の EiderEditor を普通に終了させ（未保存のタブはキャッシュに残る）、終わるのを待つ。
# pkill だと終了処理が動かず、キャッシュとセッションが書き出されないので使わない。
# 10 秒たっても終わらなければ止める
quit:
	@if pgrep -x EiderEditor > /dev/null; then \
		osascript -e "tell application id \"$$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' $(APP)/Contents/Info.plist)\" to quit"; \
		for i in $$(seq 50); do pgrep -x EiderEditor > /dev/null || break; sleep 0.2; done; \
		if pgrep -x EiderEditor > /dev/null; then echo "EiderEditor did not quit; quit it and try again" >&2; exit 1; fi; \
	fi

# 作成して起動する（起動中なら先に終了する）
run: build quit
	open $(APP)

# build したものを /Applications に入れて開く（起動中なら先に終了する）
install: build quit
	rm -rf "$(INSTALLED_APP)"
	ditto $(APP) "$(INSTALLED_APP)"
	open "$(INSTALLED_APP)"
	@echo "Installed $(INSTALLED_APP)"

# 中核ロジック（EiderCore）のテスト
test:
	swift test

clean:
	rm -rf .build build
