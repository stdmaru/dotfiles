#version 440

// Adapta ícones da bandeja (feitos para painel escuro) ao tema claro, como um
// ícone simbólico: pixels sem saturação viram a cor de texto do tema e a
// luminância deles vira opacidade. O branco fica opaco, o preto (sombras,
// contornos e recortes, como os olhos do Discord) fica transparente e as
// bordas suavizadas continuam nítidas. Pixels coloridos não mudam. `amount`
// vai de 0 (tema escuro, ícone original) a 1 (tema claro).
//
// Com o sistema em modo claro, alguns aplicativos (Claude, NetBird…) já mandam
// ícones escuros, feitos para painel claro. Para não apagá-los, o shader mede
// a luminância média das partes cinzas do ícone inteiro e só converte os
// ícones claros.
//
// Recompile depois de editar:
//   /usr/lib/qt6/bin/qsb --qt6 -o trayicon-adaptive.frag.qsb trayicon-adaptive.frag

layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    float amount;
    vec4 inkColor;
};

layout(binding = 1) uniform sampler2D source;

float grayWeight(vec3 color) {
    float high = max(max(color.r, color.g), color.b);
    float low = min(min(color.r, color.g), color.b);
    float saturation = high > 0.0 ? (high - low) / high : 0.0;
    return 1.0 - smoothstep(0.12, 0.35, saturation);
}

// 1 se as partes cinzas do ícone são claras (ícone para painel escuro), 0 se
// são escuras. Amostra uma grade 8×8 do ícone.
float lightIcon() {
    float sum = 0.0;
    float total = 0.0;
    for (int y = 0; y < 8; ++y) {
        for (int x = 0; x < 8; ++x) {
            vec4 p = texture(source, (vec2(x, y) + 0.5) / 8.0);
            if (p.a <= 0.05)
                continue;
            vec3 c = p.rgb / p.a;
            float w = p.a * grayWeight(c);
            sum += w * dot(c, vec3(0.2126, 0.7152, 0.0722));
            total += w;
        }
    }
    return total > 0.0 ? smoothstep(0.3, 0.5, sum / total) : 1.0;
}

void main() {
    vec4 pixel = texture(source, qt_TexCoord0);
    if (pixel.a <= 0.0) {
        fragColor = vec4(0.0);
        return;
    }

    vec3 color = pixel.rgb / pixel.a;
    float luminance = dot(color, vec3(0.2126, 0.7152, 0.0722));

    float weight = amount > 0.0 ? amount * grayWeight(color) * lightIcon() : 0.0;
    vec3 result = mix(color, inkColor.rgb, weight);
    float alpha = pixel.a * mix(1.0, luminance, weight);
    fragColor = vec4(result * alpha, alpha) * qt_Opacity;
}
