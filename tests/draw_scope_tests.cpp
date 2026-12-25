// Drawing can run Lua (a material's proxies), and that Lua may remove the character being drawn, clear the map's
// characters or close the preview that holds it (the native loader's ADR 0454). While a DrawScope lives, what is taken
// away stays usable; it is freed when the outermost one ends, an instance before its world. Without one it is freed at
// once, as before.
// Usage: mmdhl_draw_scope_tests <native-chain.pmx>
#include "runtime.hpp"
#include "jobs.hpp"
#include <iostream>
#include "wide_main.hpp"
using namespace mmd;
int wmain(int argc,wchar_t** argv){try{
 if(argc<2)throw std::runtime_error("Usage: mmdhl_draw_scope_tests <native-chain.pmx>");
 int checks=0;auto check=[&](bool ok,const std::string& name){if(!ok)throw std::runtime_error(name);++checks;std::cout<<"PASS "<<name<<"\n";};
 auto model=parse(readFile(argv[1]));const auto alone=model.use_count();
 auto free=[&]{return model.use_count()==alone;};
 // What a draw reads of its instance.
 auto drawn=[&](Instance& p){p.poseDirty=true;p.ensureSnapshot();p.renderView=1;p.renderView=0;return p.snapshot&&p.snapshot->vertices.size()==model->vertices.size()&&p.model==model;};
 auto expired=[](World& w,uint64_t id){try{w.get(id);}catch(const std::exception&){return true;}return false;};
 {
  World host;auto id=host.create(model,Json::object());check(!free(),"an instance holds its model");
  host.remove(id);check(free()&&host.instances.empty(),"without a draw a removed instance is freed at once");
  id=host.create(model,Json::object());auto& p=host.get(id);
  {
   DrawScope draw;host.remove(id);
   check(expired(host,id),"an instance removed during a draw is gone for every other call");
   check(!free()&&drawn(p),"and stays usable for the draw");
   {DrawScope inner;}
   check(!free()&&drawn(p),"also after a draw inside the draw");
   host.remove(id);
  }
  check(free(),"it is freed when the draw ends");
  auto first=host.create(model,Json::object()),second=host.create(model,Json::object());auto& a=host.get(first);auto& b=host.get(second);
  {DrawScope draw;host.clear();check(host.instances.empty()&&drawn(a)&&drawn(b),"a map cleared during a draw");}
  check(free(),"its instances are freed when the draw ends");
  host.step(1./60,btVector3(0,0,-9.8f));check(true,"the world goes on without them");
 }
 {
  auto preview=std::make_unique<World>();auto id=preview->create(model,Json::object()),other=preview->create(model,Json::object());
  auto& p=preview->get(id);auto& q=preview->get(other);
  {
   DrawScope draw;preview->remove(id);retireWorld(std::move(preview));
   check(!preview&&drawn(p)&&drawn(q)&&p.owner->instances.size()==1,"a preview closed during a draw stays for the draw");
  }
  check(free(),"the preview and its instances are freed when the draw ends");
  preview=std::make_unique<World>();preview->create(model,Json::object());retireWorld(std::move(preview));
  check(free(),"without a draw a preview is freed at once");retireWorld(nullptr);
 }
 {
  auto host=std::make_unique<World>();auto id=host->create(model,Json::object());
  DrawScope draw;host->remove(id);host->create(model,Json::object());host.reset();
  check(free(),"a world that ends takes the instances a draw kept of it along");
 }
 {
  // A Lua error that passes a native function skips its C++ destructors: the realm's scope stays bound.
  auto* none=&world();auto realm=std::make_unique<World>();
  alignas(WorldScope) unsigned char left[sizeof(WorldScope)];new(left)WorldScope(realm.get());
  check(&world()==realm.get(),"a realm's world is bound");
  realm.reset();check(&world()==none,"a world that ends is bound no longer");
  shutdownWorld();
 }
 shutdownJobs();std::cout<<checks<<" draw scope checks passed\n";return 0;
}catch(const std::exception& e){std::cerr<<"FAIL "<<e.what()<<"\n";shutdownJobs();return 1;}}
