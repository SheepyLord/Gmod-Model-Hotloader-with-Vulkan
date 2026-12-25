// Pinned bones (ADR 0376): a manual pose on a bone that the hair and clothing physics drive holds that bone, the
// dynamic bones above it up to the first one that is not and the dynamic bones below it, as followers of the pose: the
// children inherit the pose (the user, 2026-12-07); a pose set back to rest gives the bones back to the physics. On native-chain.pmx's hair chain hanging
// from the head, for the reference and the asynchronous (v2) worlds. Uses only the interfaces the natives had
// before ADR 0376, so it runs (and fails) on them too.
// Usage: mmdhl_pinned_bone_tests <native-chain.pmx>
#include "runtime.hpp"
#include "rig.hpp"
#include "secondary.hpp"
#include "jobs.hpp"
#include <iostream>
#include "wide_main.hpp"
using namespace mmd;
int wmain(int argc,wchar_t** argv){try{
 if(argc<2)throw std::runtime_error("Usage: mmdhl_pinned_bone_tests <native-chain.pmx>");
 int checks=0;auto check=[&](bool ok,const std::string& name){if(!ok)throw std::runtime_error(name);++checks;std::cout<<"PASS "<<name<<"\n";};
 auto model=parse(readFile(argv[1]));const auto& m=*model;
 std::vector<int> hair;for(int k=0;k<8;k++)for(size_t i=0;i<m.bones.size();i++)if(m.bones[i].name=="hair"+std::to_string(k))hair.push_back(int(i));
 check(hair.size()==8,"the fixture has a hair chain of eight bones");
 const btTransform placed(btQuaternion(btVector3(0,0,1),.4f),btVector3(300,-200,20));
 for(auto backend:{"reference","cpu_mt_v2"}){
  const std::string label=std::string(backend)+": ";
  World host;auto& p=host.get(host.create(model,{{"backend","source"},{"presentationDriven",true},{"secondaryCollision",0},{"secondaryBackend",backend}}));
  std::vector<btTransform> pose;for(auto& bone:p.sourceRig->bones)pose.push_back(placed*bone.rest);
  uint64_t frame=0;auto run=[&](int frames){for(int f=0;f<frames;f++){++frame;p.submitPresentationPose(pose,frame/60.,frame);p.secondary->waitAsyncIdle();p.stepSource();}};
  // Which hair bones' bodies follow their bone instead of the simulation (the physics no longer drives the bone).
  auto followers=[&]{std::vector<int> out(hair.size(),-1);for(size_t k=0;k<hair.size();k++)out[k]=p.secondary->drives(size_t(hair[k]))?0:1;return out;};
  run(60);
  auto free=followers();bool dynamic=true;for(int f:free)dynamic=dynamic&&f==0;
  check(dynamic,label+"the hair bodies are simulated");
  // Pose the fourth hair bone 40 degrees about the head's side axis, then let the world run a second.
  const btTransform bent(btQuaternion(btVector3(1,0,0),40*SIMD_RADS_PER_DEG),btVector3(0,0,0));
  p.setBonePose(size_t(hair[3]),bent);run(60);
  auto held=followers();bool pinned=true;for(size_t k=0;k<hair.size();k++)pinned=pinned&&held[k]==1;
  std::cout<<"  "<<label<<"followers after the pose:";for(int f:held)std::cout<<" "<<f;std::cout<<"\n";
  check(pinned,label+"the posed hair bone and the hair bones above and below it follow the pose");
  // The strand is where the pose puts it, the bones below the posed one turned with it: the same pose without physics.
  std::vector<btTransform> local,global,skin,effective;evaluatePose(m,p.manual,std::vector<float>(m.morphs.size(),0.f),&p.sourceControl,&p.sourcePose,nullptr,local,global,skin,effective,p.sourceRig->bones[0].mmd);
  double off=0,turn=0;for(int k=0;k<8;k++){auto& a=p.global[size_t(hair[k])];auto& b=global[size_t(hair[k])];off=std::max(off,double((a.getOrigin()-b.getOrigin()).length()));auto d=a.getRotation().inverse()*b.getRotation();turn=std::max(turn,double(2*std::asin(std::min(1.f,btVector3(d.x(),d.y(),d.z()).length()))));}
  std::cout<<"  "<<label<<"posed strand against its pose: "<<off<<" PMX units, "<<turn*SIMD_DEGS_PER_RAD<<" degrees\n";
  check(off<1e-3&&turn<1e-3,label+"the posed strand holds its pose under the physics, the bones below it inheriting it");
  p.setBonePose(size_t(hair[3]),btTransform::getIdentity());run(10);
  auto back=followers();bool released=true;for(int f:back)released=released&&f==0;
  check(released,label+"a pose set back to rest gives the strand back to the physics");
 }
 shutdownJobs();std::cout<<checks<<" pinned bone checks passed\n";return 0;
}catch(const std::exception& e){std::cerr<<"FAIL "<<e.what()<<"\n";shutdownJobs();return 1;}}
