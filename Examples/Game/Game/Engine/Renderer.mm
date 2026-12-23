#import <SpriteKit/SpriteKit.h>
#include <string>
#include "Audio.hpp"

static const std::string kFeltShader = "shaders/felt.fsh";

void LoadTable(SpriteFrameCache *cache) {
    SKTextureAtlas *sparks = [SKTextureAtlas atlasNamed:@"Sparks"];
    cache->addSpriteFramesWithFile("sheet.plist");
    auto solid = cache->frame("eight_solid.png");
    auto stripe = cache->frame("eight_stripe.png");
    auto tip = Sprite::create("chalk_tip.png");
    auto skins = Catalog::open("Skins.car");
    auto skin = skins->image("gold");
    Audio::play(kBreak);
}
