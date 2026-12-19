APP := build/EiderEditor.app
# Xcode のビルド結果の置き場所（リポジトリの build/ の中にまとめる）
DERIVED := build/DerivedData
XCODEBUILD := xcodebuild -project EiderEditor.xcodeproj -scheme EiderEditor -derivedDataPath $(DERIVED)

.PHONY: build debug run test clean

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

run: build
	open $(APP)

# 中核ロジック（EiderCore）のテスト
test:
	swift test

clean:
	rm -rf .build build
