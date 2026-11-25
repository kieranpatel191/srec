#include "LmFace.hpp"

#include <algorithm>
#include <cmath>
#include "LmTuning.hpp"

namespace {

// MediaPipe Face Mesh 478 点关键点序号
enum FacePoint {
    kUpperLipTop = 0,
    kNoseTip = 1,
    kNoseSubnasale = 2,
    kNasion = 6,
    kGlabella = 9,
    kForeheadTop = 10,
    kLipInnerUpper = 13,
    kLipInnerLower = 14,
    kLowerLipBottom = 17,
    kEyeOuterLeft = 33,
    kLipUpperPeakLeft = 37,
    kNoseAlarOuterLeft = 49,
    kJawAngleLeft = 58,
    kMouthLeft = 61,
    kBrowOuterLeft = 70,
    kLipInnerLeft = 78,
    kLipLowerPeakLeft = 84,
    kNoseBaseLeft = 98,
    kTearTroughEndLeft = 101,
    kBrowInnerLeft = 107,
    kTearTroughStartLeft = 114,
    kCheekboneLeft = 116,
    kTearTroughOuterLeft = 118,
    kNoseBridgeMidLeft = 122,
    kCheekLeft = 123,
    kTempleLeft = 127,
    kNoseWingLeft = 129,
    kJawUpperLeft = 132,
    kEyeInnerLeft = 133,
    kJawVLeft = 136,
    kEyeLowerLeft = 145,
    kChinSideLeft = 148,
    kJawChinLeft = 150,
    kChin = 152,
    kEyeUpperLeft = 159,
    kTempleUpperLeft = 162,
    kNasalRoot = 168,
    kJawLowerLeft = 172,
    kNoseBridgeUpperLeft = 193,
    kNoseDorsumLeft = 196,
    kFaceLeft = 234,
    kEyeOuterRight = 263,
    kLipUpperPeakRight = 267,
    kNoseAlarOuterRight = 279,
    kJawAngleRight = 288,
    kMouthRight = 291,
    kBrowOuterRight = 300,
    kLipInnerRight = 308,
    kLipLowerPeakRight = 314,
    kNoseBaseRight = 327,
    kTearTroughEndRight = 330,
    kBrowInnerRight = 336,
    kTearTroughStartRight = 343,
    kCheekboneRight = 345,
    kTearTroughOuterRight = 347,
    kNoseBridgeMidRight = 351,
    kCheekRight = 352,
    kTempleRight = 356,
    kNoseWingRight = 358,
    kJawUpperRight = 361,
    kEyeInnerRight = 362,
    kJawVRight = 365,
    kEyeLowerRight = 374,
    kChinSideRight = 377,
    kJawChinRight = 379,
    kEyeUpperRight = 386,
    kTempleUpperRight = 389,
    kJawLowerRight = 397,
    kNoseBridgeUpperRight = 417,
    kNoseDorsumRight = 419,
    kFaceRight = 454,
    kIrisLeft = 468,
    kIrisRight = 473,
};

struct Vec2 {
    float x;
    float y;
};

Vec2 Point(const LmFace& face, int index) {
    return Vec2{face.x[index], face.y[index]};
}

Vec2 Lerp(const Vec2& a, const Vec2& b, float t) {
    return Vec2{a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t};
}

float Distance(const Vec2& a, const Vec2& b) {
    return std::sqrt((a.x - b.x) * (a.x - b.x) + (a.y - b.y) * (a.y - b.y));
}

Vec2 Normalize(const Vec2& v, const Vec2& fallback) {
    const float len = std::sqrt(v.x * v.x + v.y * v.y);
    return len > 1e-4f ? Vec2{v.x / len, v.y / len} : fallback;
}

/// 将点 p 正交投影到以 origin 为起点、unitAxis 为单位方向的轴线上（保证变形严格垂直中轴，不歪斜）
Vec2 ProjectOntoAxis(const Vec2& p, const Vec2& origin, const Vec2& unitAxis) {
    const float t = (p.x - origin.x) * unitAxis.x + (p.y - origin.y) * unitAxis.y;
    return Vec2{origin.x + unitAxis.x * t, origin.y + unitAxis.y * t};
}

void AddOp(std::vector<LmWarpOp>& ops, const LmWarpOp& op) {
    if (ops.size() < LM_MAX_WARP_OPS) {
        ops.push_back(op);
    }
}

// 把 from 处的内容朝 target 方向推 amount 像素
void AddPull(std::vector<LmWarpOp>& ops, const Vec2& from, const Vec2& target, float amount, float radius) {
    const float length = Distance(from, target);
    if (length < 0.5f || std::fabs(amount) < 0.01f || radius < 1.0f) {
        return;
    }
    LmWarpOp op;
    op.cx = from.x;
    op.cy = from.y;
    op.dx = (target.x - from.x) / length * amount;
    op.dy = (target.y - from.y) / length * amount;
    op.radius = radius;
    op.kind = 0.0f;
    AddOp(ops, op);
}

// 沿单位向量 unitDir 方向平移 amount 像素
void AddShift(std::vector<LmWarpOp>& ops, const Vec2& center, const Vec2& unitDir, float amount, float radius) {
    if (std::fabs(amount) < 0.01f || radius < 1.0f) {
        return;
    }
    LmWarpOp op;
    op.cx = center.x;
    op.cy = center.y;
    op.dx = unitDir.x * amount;
    op.dy = unitDir.y * amount;
    op.radius = radius;
    op.kind = 0.0f;
    AddOp(ops, op);
}

void AddScale(std::vector<LmWarpOp>& ops, const Vec2& center, float amount, float radius) {
    if (std::fabs(amount) < 0.001f || radius < 1.0f) {
        return;
    }
    LmWarpOp op;
    op.cx = center.x;
    op.cy = center.y;
    op.dx = amount;
    op.radius = radius;
    op.kind = 1.0f;
    AddOp(ops, op);
}

} // namespace

int LmBuildWarpOps(const LmFace& face, const LmParams& params, std::vector<LmWarpOp>& ops) {
    const size_t before = ops.size();
    const LmTuning& tuning = LmGetTuning();

    const Vec2 top = Point(face, kForeheadTop);
    const Vec2 chin = Point(face, kChin);
    const Vec2 nose = Point(face, kNoseTip);
    const Vec2 nasion = Point(face, kNasion);
    const Vec2 subnasale = Point(face, kNoseSubnasale);
    const float faceWidth = Distance(Point(face, kFaceLeft), Point(face, kFaceRight));
    const float faceHeight = Distance(top, chin);
    if (faceWidth < 8.0f || faceHeight < 8.0f) {
        return 0;
    }

    const Vec2 faceDown = Normalize(Vec2{chin.x - top.x, chin.y - top.y}, Vec2{0.0f, 1.0f});
    const Vec2 nasalAxis = Normalize(Vec2{subnasale.x - nasion.x, subnasale.y - nasion.y}, faceDown);
    const Vec2 lower = Lerp(nose, chin, 0.5f);

    // 1. 自然瘦脸：脸颊到下颌整体内收
    if (params.faceOverall > 0.001f) {
        const float amount = params.faceOverall * faceWidth * tuning.reshapeOverall;
        const float radius = faceWidth * 0.42f;
        AddPull(ops, Point(face, kJawUpperLeft), lower, amount, radius);
        AddPull(ops, Point(face, kJawUpperRight), lower, amount, radius);
        AddPull(ops, Point(face, kJawAngleLeft), lower, amount, radius);
        AddPull(ops, Point(face, kJawAngleRight), lower, amount, radius);
    }

    // 2. V 脸收尖（剪映同款）：下颌下缘向颏上中点流畅聚拢
    if (params.vFace > 0.001f) {
        const Vec2 vTarget = Lerp(Point(face, kLowerLipBottom), chin, 0.42f);
        const float amount = params.vFace * faceWidth * 0.026f;
        const float radius = faceWidth * 0.34f;
        AddPull(ops, Point(face, kJawVLeft), vTarget, amount, radius);
        AddPull(ops, Point(face, kJawVRight), vTarget, amount, radius);
        AddPull(ops, Point(face, kJawChinLeft), vTarget, amount * 0.75f, radius * 0.85f);
        AddPull(ops, Point(face, kJawChinRight), vTarget, amount * 0.75f, radius * 0.85f);
    }

    // 3. 精致窄脸：中庭两侧最宽处垂直中轴内收
    if (params.faceCut > 0.001f) {
        const float amount = params.faceCut * faceWidth * tuning.reshapeFaceCut * 1.4f;
        const float radius = faceWidth * 0.40f;
        const Vec2 fL = Point(face, kFaceLeft);
        const Vec2 fR = Point(face, kFaceRight);
        AddPull(ops, fL, ProjectOntoAxis(fL, top, faceDown), amount, radius);
        AddPull(ops, fR, ProjectOntoAxis(fR, top, faceDown), amount, radius);
        const Vec2 cL = Point(face, kCheekLeft);
        const Vec2 cR = Point(face, kCheekRight);
        AddPull(ops, cL, ProjectOntoAxis(cL, top, faceDown), amount * 0.7f, radius);
        AddPull(ops, cR, ProjectOntoAxis(cR, top, faceDown), amount * 0.7f, radius);
    }

    // 4. 柔和颧骨
    if (params.cheekbone > 0.001f) {
        const float amount = params.cheekbone * faceWidth * tuning.reshapeCheek * 1.35f;
        const float radius = faceWidth * 0.30f;
        const Vec2 cbL = Point(face, kCheekboneLeft);
        const Vec2 cbR = Point(face, kCheekboneRight);
        AddPull(ops, cbL, ProjectOntoAxis(cbL, top, faceDown), amount, radius);
        AddPull(ops, cbR, ProjectOntoAxis(cbR, top, faceDown), amount, radius);
    }

    // 5. 清晰下颌
    if (params.jaw > 0.001f) {
        const float amount = params.jaw * faceWidth * tuning.reshapeJaw * 1.35f;
        const float radius = faceWidth * 0.30f;
        AddPull(ops, Point(face, kJawAngleLeft), lower, amount, radius);
        AddPull(ops, Point(face, kJawAngleRight), lower, amount, radius);
        AddPull(ops, Point(face, kJawLowerLeft), lower, amount * 0.8f, radius);
        AddPull(ops, Point(face, kJawLowerRight), lower, amount * 0.8f, radius);
    }

    // 6. 丰太阳穴（改善太阳穴凹陷，塑造流畅鹅蛋轮廓）
    if (params.temple > 0.001f) {
        const float amount = params.temple * faceWidth * 0.018f;
        const float radius = faceWidth * 0.28f;
        const int templePts[4] = {kTempleLeft, kTempleRight, kTempleUpperLeft, kTempleUpperRight};
        for (int i = 0; i < 4; ++i) {
            const Vec2 tp = Point(face, templePts[i]);
            const Vec2 mid = ProjectOntoAxis(tp, top, faceDown);
            const Vec2 outward = Vec2{tp.x + (tp.x - mid.x), tp.y + (tp.y - mid.y)};
            AddPull(ops, tp, outward, amount * (i < 2 ? 1.0f : 0.75f), radius);
        }
    }

    // 7. 下巴长短（0.5 中性，>0.5 拉长翘下巴，<0.5 缩下巴）
    const float chinAmount = (params.chinLength - 0.5f) * 2.0f;
    if (std::fabs(chinAmount) > 0.002f) {
        const float shift = chinAmount * faceHeight * 0.032f;
        AddShift(ops, chin, faceDown, shift, faceWidth * 0.34f);
        AddShift(ops, Point(face, kChinSideLeft), faceDown, shift * 0.55f, faceWidth * 0.24f);
        AddShift(ops, Point(face, kChinSideRight), faceDown, shift * 0.55f, faceWidth * 0.24f);
    }

    // 8. 精致瘦鼻翼（修复：严格垂直鼻中轴线对称内收，绝不拉歪鼻孔；>0.5 变窄变小）
    const float noseAmount = (params.noseWing - 0.5f) * 2.0f;
    if (std::fabs(noseAmount) > 0.002f) {
        const float noseWidthPx = std::max(Distance(Point(face, kNoseWingLeft), Point(face, kNoseWingRight)), faceWidth * 0.18f);
        const float amount = noseAmount * noseWidthPx * 0.145f;
        const float wingRadius = noseWidthPx * 0.68f;
        const Vec2 wingL = Point(face, kNoseWingLeft);
        const Vec2 wingR = Point(face, kNoseWingRight);
        const Vec2 alarL = Point(face, kNoseAlarOuterLeft);
        const Vec2 alarR = Point(face, kNoseAlarOuterRight);
        const Vec2 baseL = Point(face, kNoseBaseLeft);
        const Vec2 baseR = Point(face, kNoseBaseRight);
        AddPull(ops, wingL, ProjectOntoAxis(wingL, nasion, nasalAxis), amount, wingRadius);
        AddPull(ops, wingR, ProjectOntoAxis(wingR, nasion, nasalAxis), amount, wingRadius);
        AddPull(ops, alarL, ProjectOntoAxis(alarL, nasion, nasalAxis), amount * 0.65f, wingRadius * 0.85f);
        AddPull(ops, alarR, ProjectOntoAxis(alarR, nasion, nasalAxis), amount * 0.65f, wingRadius * 0.85f);
        AddPull(ops, baseL, ProjectOntoAxis(baseL, nasion, nasalAxis), amount * 0.55f, wingRadius * 0.75f);
        AddPull(ops, baseR, ProjectOntoAxis(baseR, nasion, nasalAxis), amount * 0.55f, wingRadius * 0.75f);
    }

    // 9. 高挺窄鼻梁（鼻背山根向鼻中线收窄立挺）
    if (params.noseBridge > 0.001f) {
        const float noseWidthPx = std::max(Distance(Point(face, kNoseWingLeft), Point(face, kNoseWingRight)), faceWidth * 0.18f);
        const float amount = params.noseBridge * noseWidthPx * 0.11f;
        const float bridgeRadius = noseWidthPx * 0.58f;
        const int bridgePairs[6] = {
            kNoseBridgeUpperLeft, kNoseBridgeUpperRight,
            kNoseBridgeMidLeft, kNoseBridgeMidRight,
            kNoseDorsumLeft, kNoseDorsumRight,
        };
        for (int i = 0; i < 6; ++i) {
            const Vec2 bp = Point(face, bridgePairs[i]);
            AddPull(ops, bp, ProjectOntoAxis(bp, nasion, nasalAxis), amount, bridgeRadius);
        }
    }

    // 10. 鼻尖长短（0.5 中性，<0.5 缩鼻微翘，>0.5 拉长鼻尖）
    const float noseLenAmount = (params.noseLength - 0.5f) * 2.0f;
    if (std::fabs(noseLenAmount) > 0.002f) {
        const float shift = noseLenAmount * faceHeight * 0.022f;
        AddShift(ops, nose, nasalAxis, shift, faceWidth * 0.17f);
        AddShift(ops, subnasale, nasalAxis, shift * 0.65f, faceWidth * 0.15f);
    }

    // 11. 发际额头（0.5 中性，>0.5 发际线上移，<0.5 下移）
    const float foreheadAmount = (params.forehead - 0.5f) * 2.0f;
    if (std::fabs(foreheadAmount) > 0.002f) {
        const Vec2 beyond = Vec2{top.x + (top.x - chin.x), top.y + (top.y - chin.y)};
        AddPull(ops, top, beyond, foreheadAmount * faceHeight * tuning.reshapeForehead * 1.6f, faceWidth * 0.55f);
    }

    // 12. 眼部精雕：大眼、眼距、眼尾角度、开内眼角
    const Vec2 eyeOuterL = Point(face, kEyeOuterLeft);
    const Vec2 eyeInnerL = Point(face, kEyeInnerLeft);
    const Vec2 eyeOuterR = Point(face, kEyeOuterRight);
    const Vec2 eyeInnerR = Point(face, kEyeInnerRight);
    const float leftEyeW = Distance(eyeOuterL, eyeInnerL);
    const float rightEyeW = Distance(eyeOuterR, eyeInnerR);
    const Vec2 eyeCenterL = Point(face, kIrisLeft);
    const Vec2 eyeCenterR = Point(face, kIrisRight);

    if (params.eyeSize > 0.001f) {
        AddScale(ops, eyeCenterL, params.eyeSize * tuning.reshapeEye * 1.15f, leftEyeW * 1.18f);
        AddScale(ops, eyeCenterR, params.eyeSize * tuning.reshapeEye * 1.15f, rightEyeW * 1.18f);
    }

    const float eyeDistAmount = (params.eyeDistance - 0.5f) * 2.0f;
    if (std::fabs(eyeDistAmount) > 0.002f) {
        const Vec2 interEye = Normalize(Vec2{eyeCenterR.x - eyeCenterL.x, eyeCenterR.y - eyeCenterL.y}, Vec2{1.0f, 0.0f});
        const float shift = eyeDistAmount * ((leftEyeW + rightEyeW) * 0.5f) * 0.15f;
        // >0.5 开阔外移，<0.5 聚拢拉近
        AddShift(ops, eyeCenterL, interEye, -shift, leftEyeW * 1.25f);
        AddShift(ops, eyeCenterR, interEye, shift, rightEyeW * 1.25f);
    }

    const float eyeAngleAmount = (params.eyeAngle - 0.5f) * 2.0f;
    if (std::fabs(eyeAngleAmount) > 0.002f) {
        const Vec2 upDir = Vec2{-faceDown.x, -faceDown.y};
        AddShift(ops, eyeOuterL, upDir, eyeAngleAmount * leftEyeW * 0.16f, leftEyeW * 0.72f);
        AddShift(ops, eyeOuterR, upDir, eyeAngleAmount * rightEyeW * 0.16f, rightEyeW * 0.72f);
    }

    if (params.innerEyeCorner > 0.001f) {
        const Vec2 root = Point(face, kNasalRoot);
        AddPull(ops, eyeInnerL, root, params.innerEyeCorner * leftEyeW * 0.12f, leftEyeW * 0.55f);
        AddPull(ops, eyeInnerR, root, params.innerEyeCorner * rightEyeW * 0.12f, rightEyeW * 0.55f);
    }

    // 13. 唇部与人中精雕：樱桃小嘴、丰唇饱满、微笑嘴角、缩短人中
    const Vec2 mouthL = Point(face, kMouthLeft);
    const Vec2 mouthR = Point(face, kMouthRight);
    const Vec2 lipTop = Point(face, kUpperLipTop);
    const Vec2 lipBot = Point(face, kLowerLipBottom);
    const Vec2 mouthCenter = Lerp(mouthL, mouthR, 0.5f);
    const float mouthW = std::max(Distance(mouthL, mouthR), faceWidth * 0.20f);

    if (params.mouthShrink > 0.001f) {
        AddScale(ops, mouthCenter, -params.mouthShrink * 0.15f, mouthW * 0.90f);
        AddPull(ops, mouthL, mouthCenter, params.mouthShrink * mouthW * 0.06f, mouthW * 0.55f);
        AddPull(ops, mouthR, mouthCenter, params.mouthShrink * mouthW * 0.06f, mouthW * 0.55f);
    }

    if (params.lipPlump > 0.001f) {
        const Vec2 upDir = Vec2{-faceDown.x, -faceDown.y};
        const float plumpShift = params.lipPlump * mouthW * 0.075f;
        const float plumpRadius = mouthW * 0.40f;
        AddShift(ops, lipTop, upDir, plumpShift, plumpRadius);
        AddShift(ops, Point(face, kLipUpperPeakLeft), upDir, plumpShift * 0.85f, plumpRadius * 0.85f);
        AddShift(ops, Point(face, kLipUpperPeakRight), upDir, plumpShift * 0.85f, plumpRadius * 0.85f);
        AddShift(ops, lipBot, faceDown, plumpShift * 1.05f, plumpRadius);
        AddShift(ops, Point(face, kLipLowerPeakLeft), faceDown, plumpShift * 0.85f, plumpRadius * 0.85f);
        AddShift(ops, Point(face, kLipLowerPeakRight), faceDown, plumpShift * 0.85f, plumpRadius * 0.85f);
    }

    if (params.mouthSmile > 0.001f) {
        const Vec2 upDir = Vec2{-faceDown.x, -faceDown.y};
        const float smileShift = params.mouthSmile * mouthW * 0.11f;
        const float smileRadius = mouthW * 0.44f;
        AddShift(ops, mouthL, upDir, smileShift, smileRadius);
        AddShift(ops, mouthR, upDir, smileShift, smileRadius);
    }

    if (params.philtrumShorten > 0.001f) {
        const float lift = params.philtrumShorten * faceHeight * 0.017f;
        AddPull(ops, lipTop, subnasale, lift, mouthW * 0.62f);
        AddPull(ops, mouthCenter, subnasale, lift * 0.55f, mouthW * 0.75f);
    }

    // 14. 小头：以脸中心整体缩小，放在最后，作用在前面的结果之上
    if (params.shrinkHead > 0.001f) {
        const Vec2 center = Lerp(top, chin, 0.5f);
        AddScale(ops, center, -params.shrinkHead * tuning.reshapeShrinkHead, faceHeight * 1.25f);
    }

    return static_cast<int>(ops.size() - before);
}

namespace {

// 以 center 为中心、长轴沿 axis 方向的椭圆区域
void AddRegion(std::vector<LmRegion>& regions, const Vec2& center, const Vec2& axis, float majorRadius,
               float minorRadius, float strength, LmRegionKind kind) {
    const float length = std::sqrt(axis.x * axis.x + axis.y * axis.y);
    if (regions.size() >= LM_MAX_REGIONS || length < 0.001f || majorRadius < 1.0f || minorRadius < 1.0f ||
        strength < 0.001f) {
        return;
    }
    const float ax = axis.x / length;
    const float ay = axis.y / length;
    LmRegion region;
    region.cx = center.x;
    region.cy = center.y;
    region.ux = ax / majorRadius;
    region.uy = ay / majorRadius;
    region.vx = -ay / minorRadius;
    region.vy = ax / minorRadius;
    region.strength = strength;
    region.kind = static_cast<float>(kind);
    regions.push_back(region);
}

} // namespace

int LmBuildRegions(const LmFace& face, const LmParams& params, std::vector<LmRegion>& regions) {
    const size_t before = regions.size();

    const Vec2 top = Point(face, kForeheadTop);
    const Vec2 chin = Point(face, kChin);
    const float faceHeight = Distance(top, chin);
    if (faceHeight < 8.0f) {
        return 0;
    }
    const Vec2 down = Vec2{(chin.x - top.x) / faceHeight, (chin.y - top.y) / faceHeight};

    // 磨皮 / 红润 / 匀肤 / 去纹 / 美妆 共用人脸范围与五官保护区
    const bool needsFaceAndProtect = params.smooth > 0.001f || params.rosy > 0.001f || params.evenSkin > 0.001f ||
                                     params.removeTearTrough > 0.001f || params.removeForeheadLines > 0.001f ||
                                     params.makeupMakeupIntensity > 0.001f;
    if (needsFaceAndProtect) {
        const float faceWidth = Distance(Point(face, kFaceLeft), Point(face, kFaceRight));
        AddRegion(regions, Lerp(top, chin, 0.5f), Vec2{chin.x - top.x, chin.y - top.y},
                  faceHeight * 0.56f, faceWidth * 0.56f, 1.0f, LM_REGION_FACE);
        const int outer[2] = {kEyeOuterLeft, kEyeOuterRight};
        const int inner[2] = {kEyeInnerLeft, kEyeInnerRight};
        const int upperLid[2] = {kEyeUpperLeft, kEyeUpperRight};
        const int lowerLid[2] = {kEyeLowerLeft, kEyeLowerRight};
        for (int i = 0; i < 2; ++i) {
            const Vec2 a = Point(face, outer[i]);
            const Vec2 b = Point(face, inner[i]);
            const Vec2 u = Point(face, upperLid[i]);
            const Vec2 l = Point(face, lowerLid[i]);
            const float eyeWidth = Distance(a, b);
            const float eyeOpen = Distance(u, l);
            // 眼睛保护区严格贴合眼球与上下睫毛根部，不向下外溢阻挡眼下泪沟与面中黑沟磨皮
            const Vec2 eyeCenter = Lerp(u, l, 0.45f);
            AddRegion(regions, eyeCenter, Vec2{b.x - a.x, b.y - a.y},
                      eyeWidth * 0.64f, std::max(eyeOpen * 0.76f, eyeWidth * 0.18f), 1.0f, LM_REGION_PROTECT);
        }
        const int browInner[2] = {kBrowInnerLeft, kBrowInnerRight};
        const int browOuter[2] = {kBrowOuterLeft, kBrowOuterRight};
        for (int i = 0; i < 2; ++i) {
            const Vec2 a = Point(face, browOuter[i]);
            const Vec2 b = Point(face, browInner[i]);
            const float length = Distance(a, b);
            AddRegion(regions, Lerp(a, b, 0.5f), Vec2{b.x - a.x, b.y - a.y},
                      length * 0.62f, length * 0.20f, 1.0f, LM_REGION_PROTECT);
        }
        const Vec2 left = Point(face, kMouthLeft);
        const Vec2 right = Point(face, kMouthRight);
        const Vec2 upper = Point(face, kLipInnerUpper);
        const Vec2 lower = Point(face, kLipInnerLower);
        const float mouthWidth = Distance(left, right);
        AddRegion(regions, Vec2{(left.x + right.x + upper.x + lower.x) * 0.25f, (left.y + right.y + upper.y + lower.y) * 0.25f},
                  Vec2{right.x - left.x, right.y - left.y}, mouthWidth * 0.58f,
                  std::max(mouthWidth * 0.22f, Distance(upper, lower) * 0.9f), 1.0f, LM_REGION_PROTECT);

        // 鼻梁与鼻头中轴立体侧影保护带：防止泪沟/面中包络磨皮冲淡山根与鼻背两侧的自然立体鼻影
        const Vec2 nasion = Point(face, kNasion);
        const Vec2 noseTip = Point(face, kNoseTip);
        const float noseBridgeLen = Distance(nasion, noseTip);
        const float alarSpan = Distance(Point(face, kNoseAlarOuterLeft), Point(face, kNoseAlarOuterRight));
        if (noseBridgeLen > 4.0f && alarSpan > 4.0f) {
            AddRegion(regions, Lerp(nasion, noseTip, 0.50f),
                      Vec2{noseTip.x - nasion.x, noseTip.y - nasion.y},
                      noseBridgeLen * 0.62f, alarSpan * 0.42f, 0.92f, LM_REGION_PROTECT);
        }
    }

    // 1. 白牙：内唇围成的区域
    if (params.whitenTeeth > 0.001f) {
        const Vec2 left = Point(face, kLipInnerLeft);
        const Vec2 right = Point(face, kLipInnerRight);
        const Vec2 upper = Point(face, kLipInnerUpper);
        const Vec2 lower = Point(face, kLipInnerLower);
        const float width = Distance(left, right);
        const float opening = Distance(upper, lower);
        if (opening > width * 0.06f) {
            const Vec2 center = Vec2{(left.x + right.x + upper.x + lower.x) * 0.25f,
                                     (left.y + right.y + upper.y + lower.y) * 0.25f};
            AddRegion(regions, center, Vec2{right.x - left.x, right.y - left.y}, width * 0.52f, opening * 0.62f,
                      params.whitenTeeth, LM_REGION_TEETH);
        }
    }

    // 2. 眼神亮眼：清澈眼白 + 提升瞳孔眼神光（闭眼时高度趋近 0 自动跳过）
    if (params.brightenEyes > 0.001f) {
        const int outer[2] = {kEyeOuterLeft, kEyeOuterRight};
        const int inner[2] = {kEyeInnerLeft, kEyeInnerRight};
        const int upperLid[2] = {kEyeUpperLeft, kEyeUpperRight};
        const int lowerLid[2] = {kEyeLowerLeft, kEyeLowerRight};
        for (int i = 0; i < 2; ++i) {
            const Vec2 a = Point(face, outer[i]);
            const Vec2 b = Point(face, inner[i]);
            const Vec2 u = Point(face, upperLid[i]);
            const Vec2 l = Point(face, lowerLid[i]);
            const float eyeW = Distance(a, b);
            const float eyeOpen = Distance(u, l);
            if (eyeOpen > eyeW * 0.12f) {
                AddRegion(regions, Lerp(u, l, 0.5f), Vec2{b.x - a.x, b.y - a.y},
                          eyeW * 0.54f, eyeOpen * 0.65f, params.brightenEyes, LM_REGION_BRIGHT_EYES);
            }
        }
    }

    // 3. 鼻泪沟纹与面中斜沟（含眼下泪沟 + 延伸至苹果肌中部的印第安纹黑沟与毛孔暗沉区）：
    //    双椭圆无缝并集覆盖从下眼睑下方、鼻梁中下侧（114->49）斜穿面中（101）至苹果肌（50/280, 118/347）的完整三角区，
    //    同时避开鼻梁骨立体侧影、下睫毛与下方胡须/法令纹区
    if (params.removeTearTrough > 0.001f) {
        const int innerEye[2] = {kEyeInnerLeft, kEyeInnerRight};
        const int outerEye[2] = {kEyeOuterLeft, kEyeOuterRight};
        const int lowerLid[2] = {kEyeLowerLeft, kEyeLowerRight};
        const int troughUpper[2] = {kTearTroughStartLeft, kTearTroughStartRight}; // 114 / 343
        const int alarOuter[2] = {kNoseAlarOuterLeft, kNoseAlarOuterRight};       // 49 / 279
        const int malarMid[2] = {kTearTroughEndLeft, kTearTroughEndRight};        // 101 / 330
        const int malarOuter[2] = {kTearTroughOuterLeft, kTearTroughOuterRight};  // 118 / 347
        const int appleCheek[2] = {50, 280};                                      // 苹果肌中心
        for (int i = 0; i < 2; ++i) {
            const float eyeW = Distance(Point(face, outerEye[i]), Point(face, innerEye[i]));
            const Vec2 inner = Point(face, innerEye[i]);
            const Vec2 lid = Point(face, lowerLid[i]);
            const Vec2 p114 = Point(face, troughUpper[i]);
            const Vec2 p49 = Point(face, alarOuter[i]);
            const Vec2 p101 = Point(face, malarMid[i]);
            const Vec2 p118 = Point(face, malarOuter[i]);
            const Vec2 p50 = Point(face, appleCheek[i]);

            // 子区 A：上段眼下泪沟至苹果肌上缘（内侧从鼻梁侧壁外退，保护立体鼻影；外侧放宽平滑过渡）
            const Vec2 rawUpperInner = Lerp(Vec2{inner.x + down.x * eyeW * 0.26f, inner.y + down.y * eyeW * 0.26f}, p114, 0.50f);
            const Vec2 upperStart = Lerp(rawUpperInner, p101, 0.26f);
            const Vec2 upperEnd = Lerp(p101, p118, 0.72f);
            const float upperLen = Distance(upperStart, upperEnd);
            if (upperLen > 2.0f) {
                AddRegion(regions, Lerp(upperStart, upperEnd, 0.52f),
                          Vec2{upperEnd.x - upperStart.x, upperEnd.y - upperStart.y},
                          upperLen * 0.96f, std::max(eyeW * 0.42f, upperLen * 0.40f),
                          params.removeTearTrough, LM_REGION_TEAR_TROUGH);
            }

            // 子区 B：中段面中斜沟（覆盖面中斜向黑沟及周围毛孔区，内侧避开鼻翼侧壁，外下侧宽羽化融入苹果肌）
            const Vec2 midInnerRaw = Lerp(p114, p49, 0.56f);
            const Vec2 midStart = Lerp(midInnerRaw, p101, 0.36f);
            const Vec2 midEnd = Vec2{Lerp(p50, p118, 0.35f).x + (p118.x - p114.x) * 0.14f,
                                     Lerp(p50, p118, 0.35f).y + down.y * eyeW * 0.10f};
            const float midLen = Distance(midStart, midEnd);
            if (midLen > 2.0f) {
                const Vec2 midCenter = Lerp(p101, Lerp(midStart, midEnd, 0.54f), 0.62f);
                const float verticalSpan = std::max(eyeW * 0.54f, Distance(lid, p49) * 0.45f);
                AddRegion(regions, midCenter,
                          Vec2{midEnd.x - midStart.x, midEnd.y - midStart.y},
                          std::max(midLen * 0.98f, eyeW * 0.84f), verticalSpan,
                          params.removeTearTrough, LM_REGION_TEAR_TROUGH);
            }
        }
    }

    // 4. 黑眼圈/眼袋：每只眼睛下眼睑的下方
    if (params.removePouch > 0.001f) {
        const int outer[2] = {kEyeOuterLeft, kEyeOuterRight};
        const int inner[2] = {kEyeInnerLeft, kEyeInnerRight};
        const int lowerLid[2] = {kEyeLowerLeft, kEyeLowerRight};
        for (int i = 0; i < 2; ++i) {
            const Vec2 a = Point(face, outer[i]);
            const Vec2 b = Point(face, inner[i]);
            const Vec2 lid = Point(face, lowerLid[i]);
            const float eyeWidth = Distance(a, b);
            const Vec2 center = Vec2{lid.x + down.x * eyeWidth * 0.38f, lid.y + down.y * eyeWidth * 0.38f};
            AddRegion(regions, center, Vec2{b.x - a.x, b.y - a.y}, eyeWidth * 0.72f, eyeWidth * 0.34f,
                      params.removePouch, LM_REGION_SOFTEN);
        }
    }

    // 5. 法令纹：从鼻翼外侧到嘴角外侧的一条窄带
    if (params.removeSmileFolds > 0.001f) {
        const int wing[2] = {kNoseWingLeft, kNoseWingRight};
        const int mouth[2] = {kMouthLeft, kMouthRight};
        const Vec2 nose = Point(face, kNoseTip);
        for (int i = 0; i < 2; ++i) {
            const Vec2 w = Point(face, wing[i]);
            const Vec2 m = Point(face, mouth[i]);
            const Vec2 start = Vec2{w.x + (w.x - nose.x) * 0.35f, w.y + (w.y - nose.y) * 0.35f};
            const Vec2 end = Vec2{m.x + (m.x - nose.x) * 0.30f, m.y + (m.y - nose.y) * 0.30f};
            const float length = Distance(start, end);
            const Vec2 center = Lerp(start, end, 0.5f);
            AddRegion(regions, center, Vec2{end.x - start.x, end.y - start.y}, length * 0.62f, length * 0.24f,
                      params.removeSmileFolds, LM_REGION_FOLDS);
        }
    }

    // 6. 抬头纹与眉间川字纹：额头中上部横向带 + 眉间区（眉毛由 LM_REGION_PROTECT 自动保护）
    if (params.removeForeheadLines > 0.001f) {
        const float faceWidth = Distance(Point(face, kFaceLeft), Point(face, kFaceRight));
        const Vec2 glabella = Point(face, kGlabella);
        const Vec2 foreheadCenter = Lerp(top, glabella, 0.52f);
        const Vec2 horizontal = Vec2{-down.y, down.x};
        AddRegion(regions, foreheadCenter, horizontal, faceWidth * 0.36f, faceHeight * 0.13f,
                  params.removeForeheadLines, LM_REGION_FOREHEAD_LINE);
        AddRegion(regions, glabella, down, faceHeight * 0.08f, faceWidth * 0.10f,
                  params.removeForeheadLines * 0.85f, LM_REGION_FOREHEAD_LINE);
    }

    return static_cast<int>(regions.size() - before);
}
